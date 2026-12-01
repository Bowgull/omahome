import AVFoundation
import Capacitor
import Foundation
import Speech

// Hold-to-talk (CONTRACT.md "OmaSpeech"). The page owns the screen; this only listens.
// iOS 26: SpeechAnalyzer + DictationTranscriber (OmaSpeechAnalyzer.swift). iOS 17/18: SFSpeechRecognizer on the phone.
// One mic tap feeds the recognizer and the level meter. prepare() (touch-down) wakes the audio session and the mic and
// keeps the last 0.4 s, so the first word isn't cut off; stop() and cancel() hand the audio back so music resumes.
@objc(OmaSpeechPlugin)
public class OmaSpeechPlugin: CAPPlugin, CAPBridgedPlugin {
    public let identifier = "OmaSpeechPlugin"
    public let jsName = "OmaSpeech"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "available", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "prepare", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "setWords", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "start", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "stop", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "cancel", returnType: CAPPluginReturnPromise),
    ]

    private let locale = Locale(identifier: "en-US")
    private lazy var recognizer = SFSpeechRecognizer(locale: locale)
    private let engine = AVAudioEngine()
    private let tap = OmaMicTap()
    private var sessionOn = false

    // the hold in progress (main thread only)
    private var hold = 0                                  // every hold gets a number; late callbacks from older ones are ignored
    private var listening = false
    private var text = ""                                 // the whole text so far
    private var sfRequest: SFSpeechAudioBufferRecognitionRequest?
    private var sfTask: SFSpeechRecognitionTask?
    private var sfKept = ""                               // iOS 17/18.0 forget earlier words after a pause: keep them here
    private var sfLast = ""
    private var dictation: AnyObject?                     // OmaDictation on iOS 26
    private var stopCall: CAPPluginCall?
    private var letGo = Date()

    private var warmth = 0                                // a prepare() with no hold after it lets the mic go after 8 s

    override public func load() {
        tap.onLevel = { [weak self] db in self?.notifyListeners("level", data: ["db": db]) }
        OmaWords.shared.locale = locale
    }

    // MARK: calls

    @objc func available(_ call: CAPPluginCall) {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            let l = locale
            Task {
                let ok = await OmaDictation.supported(l)
                if ok { Task { try? await OmaDictation.ensureModel(l) } }   // fetch the model before the first hold
                call.resolve(ok ? ["ok": true, "onDevice": true, "engine": "dictation"]
                                : ["ok": false, "onDevice": true, "engine": "dictation", "why": "English (US) speech isn't on this phone"])
            }
            return
        }
        #endif
        guard let r = recognizer else { call.resolve(["ok": false, "onDevice": false, "engine": "sf", "why": "no English (US) recognizer"]); return }
        var out: [String: Any] = ["ok": r.isAvailable && r.supportsOnDeviceRecognition, "onDevice": r.supportsOnDeviceRecognition, "engine": "sf"]
        if !r.isAvailable { out["why"] = "speech recognition is busy or off" }
        else if !r.supportsOnDeviceRecognition { out["why"] = "this phone can't recognise speech offline" }
        call.resolve(out)
    }

    @objc func prepare(_ call: CAPPluginCall) {
        warm { [weak self] why in
            if let why { call.reject(why); return }
            call.resolve()
            guard let self else { return }
            self.warmth += 1
            let w = self.warmth
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
                if self.warmth == w, !self.listening, self.stopCall == nil { self.coolDown() }
            }
        }
    }

    /// Once per launch: the hints go to every hold; the phrases become the custom language model, built in the
    /// background and cached by `version`. Holds use hints only until the model is ready.
    @objc func setWords(_ call: CAPPluginCall) {
        let hints = Array((call.getArray("hints", String.self) ?? []).prefix(100))
        let phrases = call.getArray("phrases", String.self) ?? []
        let version = call.getString("version") ?? ""
        OmaWords.shared.set(hints: hints, phrases: phrases, version: version)
        call.resolve(["model": OmaWords.shared.model != nil])
    }

    @objc func start(_ call: CAPPluginCall) {
        warm { [weak self] why in
            guard let self else { return }
            if let why { call.reject(why); return }
            self.begin(hints: OmaWords.shared.hints, model: OmaWords.shared.model, call: call)
        }
    }

    @objc func stop(_ call: CAPPluginCall) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            guard self.listening else { self.coolDown(); call.resolve(["text": self.text, "ms": 0]); return }
            self.letGo = Date()
            self.stopCall = call
            let h = self.hold
            self.tap.sink = nil                                     // no more audio
            if let r = self.sfRequest { r.endAudio() }
            #if compiler(>=6.2)
            if #available(iOS 26.0, *), let d = self.dictation as? OmaDictation {
                Task { await d.finish(); DispatchQueue.main.async { if self.hold == h { self.finish("stopped") } } }
            }
            #endif
            // the final result can fail to come: after 2 s use the last words
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { if self.hold == h { self.finish("stopped") } }
        }
    }

    @objc func cancel(_ call: CAPPluginCall) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let was = self.listening
            self.tearDown()
            if let c = self.stopCall { self.stopCall = nil; c.resolve(["text": "", "ms": 0]) }
            self.coolDown()
            if was { self.notifyListeners("ended", data: ["reason": "cancelled"]) }
            call.resolve()
        }
    }

    // MARK: listening

    private func begin(hints: [String], model: SFSpeechLanguageModel.Configuration?, call: CAPPluginCall) {
        warmth += 1
        if listening { tearDown() }
        if let c = stopCall { stopCall = nil; c.resolve(["text": text, "ms": 0]) }
        hold += 1
        let h = hold
        listening = true; text = ""; sfKept = ""; sfLast = ""

        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            let d = OmaDictation()
            d.onText = { [weak self] s in DispatchQueue.main.async { self?.heard(s, hold: h) } }
            dictation = d
            tap.attach { d.feed($0) }
            Task { [weak self] in
                do { try await d.start(locale: self?.locale ?? Locale(identifier: "en-US"), hints: hints, model: model) }
                catch { DispatchQueue.main.async { self?.failed(error, hold: h) } }
            }
            OmaHomeLog.add("talk: dictation, \(hints.count) hints, model \(model != nil)")
            call.resolve()
            return
        }
        #endif

        guard let rec = recognizer, rec.isAvailable else { listening = false; call.reject("speech recognition isn't available"); return }
        let r = SFSpeechAudioBufferRecognitionRequest()
        r.shouldReportPartialResults = true
        r.requiresOnDeviceRecognition = rec.supportsOnDeviceRecognition
        r.addsPunctuation = false
        r.contextualStrings = hints
        if let model, r.requiresOnDeviceRecognition { r.customizedLanguageModel = model }
        sfRequest = r
        sfTask = rec.recognitionTask(with: r) { [weak self] res, err in
            DispatchQueue.main.async {
                guard let self, self.hold == h, self.listening else { return }
                if let res {
                    self.heardSF(res.bestTranscription.formattedString, hold: h)
                    if res.isFinal { self.finish("stopped") }
                } else if let err {
                    if self.stopCall != nil { self.finish("stopped") } else { self.failed(err, hold: h) }
                }
            }
        }
        tap.attach { r.append($0) }
        OmaHomeLog.add("talk: sf on-device \(r.requiresOnDeviceRecognition), \(hints.count) hints, model \(model != nil)")
        call.resolve()
    }

    /// iOS 17 and 18.0 on the phone: after a pause the next partial starts over without the earlier words.
    /// When the new partial is not a continuation of the last one, keep the last one in front of it.
    private func heardSF(_ s: String, hold h: Int) {
        let last = sfLast.lowercased(), now = s.lowercased()
        if !sfLast.isEmpty, !now.hasPrefix(String(last.prefix(max(1, min(last.count, 6))))), now.count < last.count {
            sfKept = OmaSpeechPlugin.join([sfKept, sfLast])
        }
        sfLast = s
        heard(OmaSpeechPlugin.join([sfKept, s]), hold: h)
    }

    private func heard(_ s: String, hold h: Int) {
        guard hold == h, listening, s != text else { return }
        text = s
        notifyListeners("partial", data: ["text": s])
    }

    private func failed(_ e: Error, hold h: Int) {
        guard hold == h, listening else { return }
        OmaHomeLog.add("talk error: \(e.localizedDescription)")
        if stopCall != nil { finish("stopped"); return }
        tearDown(); coolDown()
        notifyListeners("ended", data: ["reason": "error: \(e.localizedDescription)"])
    }

    private func finish(_ reason: String) {
        guard listening else { return }
        let ms = Int(Date().timeIntervalSince(letGo) * 1000)
        let call = stopCall; stopCall = nil
        tearDown(); coolDown()
        call?.resolve(["text": text, "ms": ms])
        notifyListeners("ended", data: ["reason": reason])
        OmaHomeLog.add("talk: \(text.count) chars, \(ms) ms after letting go")
    }

    private func tearDown() {
        listening = false
        hold += 1
        tap.sink = nil
        sfTask?.cancel(); sfTask = nil
        sfRequest?.endAudio(); sfRequest = nil
        #if compiler(>=6.2)
        if #available(iOS 26.0, *), let d = dictation as? OmaDictation { Task { await d.cancel() } }
        #endif
        dictation = nil
    }

    // MARK: audio session and mic

    /// Asks for the mic (and speech on iOS 17/18) if needed, then wakes the audio session and the mic tap. Main thread.
    private func warm(_ done: @escaping (String?) -> Void) {
        askPermissions { [weak self] why in
            DispatchQueue.main.async {
                guard let self else { return }
                if let why { done(why); return }
                do {
                    if !self.sessionOn {
                        let s = AVAudioSession.sharedInstance()
                        try s.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker])
                        try s.setActive(true)
                        self.sessionOn = true
                    }
                    if !self.engine.isRunning {
                        let input = self.engine.inputNode
                        input.removeTap(onBus: 0)
                        self.tap.install(on: input)
                        self.engine.prepare()
                        try self.engine.start()
                    }
                    done(nil)
                } catch {
                    self.coolDown()
                    done("the microphone didn't start: \(error.localizedDescription)")
                }
            }
        }
    }

    /// Stops the mic and hands the audio session back, so music that was playing comes back.
    private func coolDown() {
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        tap.reset()
        if sessionOn {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            sessionOn = false
        }
    }

    private func askPermissions(_ done: @escaping (String?) -> Void) {
        let speech: () -> Void = {
            // asked on iOS 26 too: SpeechAnalyzer may not need it, but asking costs one prompt, once
            switch SFSpeechRecognizer.authorizationStatus() {
            case .authorized: done(nil)
            case .notDetermined: SFSpeechRecognizer.requestAuthorization { s in done(s == .authorized ? nil : "speech recognition not allowed (Settings > OmaHome)") }
            default: done("speech recognition not allowed (Settings > OmaHome)")
            }
        }
        if AVAudioApplication.shared.recordPermission == .granted { speech(); return }
        AVAudioApplication.requestRecordPermission { mic in
            if mic { speech() } else { done("microphone not allowed (Settings > OmaHome)") }
        }
    }

    static func join(_ parts: [String]) -> String {
        parts.joined(separator: " ").split(whereSeparator: { $0 == " " || $0 == "\n" }).joined(separator: " ")
    }
}

/// The one mic tap: copies each buffer, sends ~20 level readings a second (raw dBFS), keeps the last 0.4 s until a
/// hold starts, then hands every buffer to the recognizer. Runs on the audio thread, so everything is behind a lock.
final class OmaMicTap {
    var onLevel: ((Double) -> Void)?
    private let lock = NSLock()
    private var ring: [AVAudioPCMBuffer] = []
    private var ringFrames: AVAudioFrameCount = 0
    private var _sink: ((AVAudioPCMBuffer) -> Void)?
    private var lastLevel: CFTimeInterval = 0

    var sink: ((AVAudioPCMBuffer) -> Void)? {
        get { lock.lock(); defer { lock.unlock() }; return _sink }
        set { lock.lock(); _sink = newValue; lock.unlock() }
    }

    /// Start feeding a hold: the kept 0.4 s first, then live audio.
    func attach(_ f: @escaping (AVAudioPCMBuffer) -> Void) {
        lock.lock()
        let early = ring; ring = []; ringFrames = 0
        _sink = f
        lock.unlock()
        for b in early { f(b) }
    }

    func reset() { lock.lock(); ring = []; ringFrames = 0; _sink = nil; lock.unlock() }

    func install(on input: AVAudioInputNode) {
        let fmt = input.outputFormat(forBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: fmt) { [weak self] buf, _ in
            guard let self, let b = OmaMicTap.copy(buf) else { return }
            let now = CACurrentMediaTime()
            if now - self.lastLevel >= 0.05, let db = OmaMicTap.dbfs(b) { self.lastLevel = now; self.onLevel?(db) }
            self.lock.lock()
            if let s = self._sink { self.lock.unlock(); s(b); return }
            self.ring.append(b); self.ringFrames += b.frameLength
            let keep = AVAudioFrameCount(b.format.sampleRate * 0.4)
            while self.ringFrames - (self.ring.first?.frameLength ?? 0) >= keep, self.ring.count > 1 {
                self.ringFrames -= self.ring.removeFirst().frameLength
            }
            self.lock.unlock()
        }
    }

    static func dbfs(_ b: AVAudioPCMBuffer) -> Double? {
        guard let ch = b.floatChannelData?[0], b.frameLength > 0 else { return nil }
        var sum: Float = 0
        for i in 0..<Int(b.frameLength) { sum += ch[i] * ch[i] }
        let rms = sqrt(sum / Float(b.frameLength))
        return (Double(20 * log10(max(rms, 1e-7))) * 10).rounded() / 10
    }

    static func copy(_ b: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let c = AVAudioPCMBuffer(pcmFormat: b.format, frameCapacity: b.frameLength) else { return nil }
        c.frameLength = b.frameLength
        let src = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: b.audioBufferList))
        let dst = UnsafeMutableAudioBufferListPointer(c.mutableAudioBufferList)
        for (s, d) in zip(src, dst) {
            guard let sp = s.mData, let dp = d.mData else { continue }
            memcpy(dp, sp, Int(min(s.mDataByteSize, d.mDataByteSize)))
        }
        return c
    }
}

/// The page's words (CONTRACT.md setWords). The hints go straight to every hold. The phrases (about 40,000: zones,
/// dungeons, items, NPCs) become a custom language model. Building it takes a long while, so it runs in the
/// background at low priority and is cached on the phone by `version`: a later launch with the same version uses the
/// cached model at once. The mic never waits for it.
final class OmaWords {
    static let shared = OmaWords()
    var locale = Locale(identifier: "en-US")
    private let lock = NSLock()
    private var _hints: [String] = UserDefaults.standard.stringArray(forKey: "omahome.words.hints") ?? []
    private var _model: SFSpeechLanguageModel.Configuration?
    private var building: String?

    var hints: [String] { lock.lock(); defer { lock.unlock() }; return _hints }
    /// The compiled model, or nil while none is ready (then holds use hints only).
    var model: SFSpeechLanguageModel.Configuration? { lock.lock(); defer { lock.unlock() }; return _model }

    private init() {
        // a model built on an earlier launch is ready before the page even sends its words
        if let v = UserDefaults.standard.string(forKey: "omahome.words.version"), OmaWords.isBuilt(v) { _model = OmaWords.config(v) }
    }

    func set(hints: [String], phrases: [String], version raw: String) {
        let version = OmaWords.safe(raw)
        lock.lock()
        _hints = hints
        UserDefaults.standard.set(hints, forKey: "omahome.words.hints")
        if version.isEmpty || phrases.isEmpty { lock.unlock(); return }
        if OmaWords.isBuilt(version) {
            _model = OmaWords.config(version)
            UserDefaults.standard.set(version, forKey: "omahome.words.version")
            lock.unlock(); return
        }
        if building == version { lock.unlock(); return }
        building = version
        lock.unlock()
        let l = locale
        Task.detached(priority: .background) { await self.build(phrases, version: version, locale: l) }
    }

    private func build(_ phrases: [String], version: String, locale: Locale) async {
        let fm = FileManager.default
        let dir = OmaWords.folder(version)
        let t0 = Date()
        do {
            try? fm.removeItem(at: dir)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let data = SFCustomLanguageModelData(locale: locale, identifier: "com.bowgull.omahome.words", version: version)
            var seen = Set<String>()
            for p in phrases {
                let w = p.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !w.isEmpty, w.count <= 80, seen.insert(w.lowercased()).inserted else { continue }
                data.insert(phraseCount: SFCustomLanguageModelData.PhraseCount(phrase: w, count: 10))
            }
            let asset = dir.appendingPathComponent("words.bin")
            try await data.export(to: asset)
            let config = OmaWords.config(version)
            try await SFSpeechLanguageModel.prepareCustomLanguageModel(for: asset, clientIdentifier: "com.bowgull.omahome.words", configuration: config)
            fm.createFile(atPath: dir.appendingPathComponent("done").path, contents: Data())
            try? fm.removeItem(at: asset)                                    // only the compiled model is needed now
            lock.lock(); _model = config; if building == version { building = nil }; lock.unlock()
            UserDefaults.standard.set(version, forKey: "omahome.words.version")
            // older versions' models go
            for old in (try? fm.contentsOfDirectory(at: dir.deletingLastPathComponent(), includingPropertiesForKeys: nil)) ?? [] where old.lastPathComponent != version {
                try? fm.removeItem(at: old)
            }
            OmaHomeLog.add(String(format: "words model %@ built: %d phrases, %.0f s", version, seen.count, Date().timeIntervalSince(t0)))
        } catch {
            lock.lock(); if building == version { building = nil }; lock.unlock()
            OmaHomeLog.add("words model \(version) failed: \(error.localizedDescription)")
        }
    }

    private static func isBuilt(_ v: String) -> Bool { FileManager.default.fileExists(atPath: folder(v).appendingPathComponent("done").path) }

    private static func config(_ v: String) -> SFSpeechLanguageModel.Configuration {
        let d = folder(v)
        return SFSpeechLanguageModel.Configuration(languageModel: d.appendingPathComponent("lm"), vocabulary: d.appendingPathComponent("vocab"))
    }

    private static func folder(_ v: String) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("words").appendingPathComponent(v)
    }

    /// The version becomes a folder name: letters, digits, dot, dash, underscore only.
    private static func safe(_ v: String) -> String {
        String(v.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || "._-".unicodeScalars.contains($0) }.prefix(64).map(Character.init))
    }
}
