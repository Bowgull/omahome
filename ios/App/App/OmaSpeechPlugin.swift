import AVFoundation
import Capacitor
import Foundation
import QuartzCore
import Speech
import UIKit

// Hold-to-talk (CONTRACT.md "OmaSpeech"). The page owns the screen; this only listens.
// iOS 26: SpeechAnalyzer + DictationTranscriber (OmaSpeechAnalyzer.swift). iOS 17/18: SFSpeechRecognizer on the phone.
// Every press is a numbered take (OmaTake.swift): begin(id) when the finger lands, end(id) when it lifts, drop(id) to
// throw it away, and exactly one "result" for each. Takes may overlap: the next one records while the last one finishes.
// The mic stays awake 10 s after a take, so the next press starts at once, and keeps the last 0.4 s, so the first word
// isn't cut off. prepare/start/stop/cancel (one take, no number) stay for the page's small mics.
@objc(OmaSpeechPlugin)
public class OmaSpeechPlugin: CAPPlugin, CAPBridgedPlugin {
    public let identifier = "OmaSpeechPlugin"
    public let jsName = "OmaSpeech"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "available", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "setWords", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "begin", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "end", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "drop", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "prepare", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "start", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "stop", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "cancel", returnType: CAPPluginReturnPromise),
    ]

    private static let tail = 0.25, finalWait = 2.0, warmFor = 10.0, closeWait = 4.0

    private let locale = Locale(identifier: "en-US")
    private lazy var recognizer = SFSpeechRecognizer(locale: locale)
    private let mic = OmaMic()

    /// What belongs to one take besides its place in the book.
    private final class Rec {
        let audio = OmaTakeAudio<AVAudioPCMBuffer>(early: [])
        var listening = false                                 // the mic reached this take
        var letGo: Date?
        var why: String?
        var dictation: AnyObject?                             // OmaDictation on iOS 26
        var request: SFSpeechAudioBufferRecognitionRequest?
        var task: SFSpeechRecognitionTask?
        var kept = "", last = ""                              // iOS 17/18.0 forget earlier words after a pause: keep them here
        var slotOpen = false
        var stopCall: CAPPluginCall?                          // the old stop()
    }
    // everything below: main thread only
    private var recs: [Double: Rec] = [:]
    private var book: OmaTakeBook = { if #available(iOS 26.0, *) { return OmaTakeBook(slots: 2) } else { return OmaTakeBook(slots: 1) } }()
    private var warmth = 0
    private var oldId = 0.0, oldText = ""                     // the old calls use numbers below zero

    override public func load() {
        mic.onLevel = { [weak self] db in DispatchQueue.main.async { self?.notifyListeners("level", data: ["db": db]) } }
        OmaWords.shared.locale = locale
        let c = NotificationCenter.default
        c.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
            guard let t = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt, t == AVAudioSession.InterruptionType.began.rawValue else { return }
            self?.cutOff("interrupted")
        }
        c.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in self?.cutOff("interrupted") }
        c.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in self?.cutOff("interrupted"); self?.mic.rebuild() }
    }

    // MARK: calls

    @objc func available(_ call: CAPPluginCall) {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            let l = locale
            Task {
                let ok = await OmaDictation.supported(l)
                if ok { Task { await OmaDictation.warmUp(l, model: OmaWords.shared.model) } }   // the model is fetched and loaded before the first hold
                call.resolve(ok ? ["ok": true, "onDevice": true, "engine": "dictation", "takes": true]
                                : ["ok": false, "onDevice": true, "engine": "dictation", "takes": true, "why": "English (US) speech isn't on this phone"])
            }
            return
        }
        #endif
        guard let r = recognizer else { call.resolve(["ok": false, "onDevice": false, "engine": "sf", "takes": true, "why": "no English (US) recognizer"]); return }
        var out: [String: Any] = ["ok": r.isAvailable && r.supportsOnDeviceRecognition, "onDevice": r.supportsOnDeviceRecognition, "engine": "sf", "takes": true]
        if !r.isAvailable { out["why"] = "speech recognition is busy or off" }
        else if !r.supportsOnDeviceRecognition { out["why"] = "this phone can't recognise speech offline" }
        call.resolve(out)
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

    @objc func begin(_ call: CAPPluginCall) {
        guard let id = call.getDouble("id"), id > 0 else { call.reject("no take number"); return }
        DispatchQueue.main.async { self.open(id) ? call.resolve() : call.reject("already listening") }
    }
    @objc func end(_ call: CAPPluginCall) {
        guard let id = call.getDouble("id") else { call.reject("no take number"); return }
        DispatchQueue.main.async { self.letGo(id); call.resolve() }
    }
    @objc func drop(_ call: CAPPluginCall) {
        guard let id = call.getDouble("id") else { call.reject("no take number"); return }
        DispatchQueue.main.async { self.throwAway(id); call.resolve() }
    }

    // the calls from before: one take, no number
    @objc func prepare(_ call: CAPPluginCall) {
        askPermissions { why in
            if let why { call.reject(why); return }
            self.mic.on { why in DispatchQueue.main.async { if let why { call.reject(why) } else { self.coolLater(); call.resolve() } } }
        }
    }
    @objc func start(_ call: CAPPluginCall) {
        DispatchQueue.main.async {
            if self.recs[self.oldId] != nil { self.throwAway(self.oldId) }
            self.oldId -= 1; self.oldText = ""
            self.open(self.oldId) ? call.resolve() : call.reject("already listening")
        }
    }
    @objc func stop(_ call: CAPPluginCall) {
        DispatchQueue.main.async {
            guard let r = self.recs[self.oldId], r.stopCall == nil else { call.resolve(["text": self.oldText, "ms": 0]); return }
            r.stopCall = call; self.letGo(self.oldId)
        }
    }
    @objc func cancel(_ call: CAPPluginCall) { DispatchQueue.main.async { self.throwAway(self.oldId); call.resolve() } }

    // MARK: a take, from finger down to its one result

    private func open(_ id: Double) -> Bool {
        guard book.begin(id) else { return false }
        let r = Rec(); recs[id] = r; warmth += 1
        askPermissions { [weak self] why in
            guard let self else { return }
            if let why { self.done(id, "failed", why: why); return }
            self.mic.on { why in DispatchQueue.main.async {
                if let why { self.done(id, "failed", why: why); return }
                guard self.recs[id] === r, r.letGo == nil else { self.coolLater(); return }   // let go before the mic was open
                // the last take's audio ends where this one's begins: no word lands in both
                self.mic.attach(r.audio); for (k, o) in self.recs where k != id { o.audio.end() }
                r.listening = true
                if id > 0 { self.notifyListeners("state", data: ["id": id, "s": "listening"]) }
                self.pump()
            } }
        }
        return true
    }

    private func letGo(_ id: Double) {
        guard let r = recs[id], r.letGo == nil else { return }
        r.letGo = Date()
        if !r.listening { done(id, "empty"); return }
        book.set(id, .tail)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.tail) { [weak self] in
            guard let self, self.recs[id] === r else { return }
            self.mic.detach(r.audio); r.audio.end(); self.book.set(id, .finishing); self.coolLater()
            // the final words can fail to come: then the last ones heard are used
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.finalWait) { if self.recs[id] === r { self.done(id, "said", why: "late") } }
        }
    }

    private func throwAway(_ id: Double) { if recs[id] != nil { done(id, "cancelled") } }

    /// A call, Siri, the app going away: the take being said ends here. The page shows its words but doesn't send them.
    private func cutOff(_ why: String) {
        if let id = book.capturing, let r = recs[id] {
            r.why = why; mic.detach(r.audio); r.audio.end(); book.set(id, .finishing); r.letGo = Date()
            if r.listening { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { if self.recs[id] === r { self.done(id, "said") } } } else { done(id, "empty") }
        }
        warmth += 1; mic.off()
    }

    /// Exactly one result for a take, then everything of it is closed.
    private func done(_ id: Double, _ state: String, why: String? = nil) {
        guard let r = recs[id], let text = book.finish(id) else { return }
        recs[id] = nil
        mic.detach(r.audio); r.audio.end()
        var out: [String: Any] = ["state": state == "said" && text.isEmpty ? "empty" : state, "text": state == "cancelled" ? "" : text,
                                  "ms": Int(Date().timeIntervalSince(r.letGo ?? Date()) * 1000)]
        if let w = r.why ?? why { out["why"] = w }
        if id > 0 { out["id"] = id; notifyListeners("result", data: out) }
        else {
            oldText = state == "cancelled" ? "" : text
            r.stopCall?.resolve(["text": oldText, "ms": out["ms"] ?? 0])
            notifyListeners("ended", data: ["reason": state == "failed" ? "error: \(why ?? "")" : state == "cancelled" ? "cancelled" : "stopped"])
        }
        OmaHomeLog.add("talk: \(out["state"] ?? "") \(text.count) chars, \(out["ms"] ?? 0) ms after letting go\(why.map { ", " + $0 } ?? "")")
        close(r); coolLater()
    }

    // MARK: recognizers

    /// Gives waiting takes a recognizer while there is room.
    private func pump() { while let id = book.nextForSlot() { if let r = recs[id] { r.slotOpen = true; recognise(id, r) } else { book.slotFreed() } } }
    private func slotDone(_ r: Rec) { if r.slotOpen { r.slotOpen = false; book.slotFreed(); pump() } }

    private func recognise(_ id: Double, _ r: Rec) {
        let hints = OmaWords.shared.hints, model = OmaWords.shared.model
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            let l = locale
            let d = OmaDictation(); r.dictation = d
            d.onText = { [weak self] s in DispatchQueue.main.async { self?.heard(id, s) } }
            Task { [weak self] in
                var bad: Error?
                do { try await d.run(audio: r.audio, locale: l, hints: hints, model: model) } catch { bad = error }
                DispatchQueue.main.async {
                    guard let self else { return }
                    if let bad, self.recs[id] === r {
                        OmaHomeLog.add("talk error: \(bad.localizedDescription)")
                        self.done(id, self.book.text(id).isEmpty ? "failed" : "said", why: bad.localizedDescription)
                    } else if self.recs[id] === r { self.done(id, "said") }
                    self.slotDone(r)
                }
            }
            return
        }
        #endif
        guard let rec = recognizer, rec.isAvailable else { done(id, "failed", why: "speech recognition isn't available"); slotDone(r); return }
        let q = SFSpeechAudioBufferRecognitionRequest()
        q.shouldReportPartialResults = true
        q.requiresOnDeviceRecognition = rec.supportsOnDeviceRecognition
        q.addsPunctuation = false
        q.contextualStrings = hints
        if let model, q.requiresOnDeviceRecognition { q.customizedLanguageModel = model }
        r.request = q
        r.task = rec.recognitionTask(with: q) { [weak self] res, err in
            DispatchQueue.main.async {
                guard let self else { return }
                if let res, self.recs[id] === r { self.heardSF(id, r, res.bestTranscription.formattedString) }
                guard err != nil || res?.isFinal == true else { return }
                if self.recs[id] === r { self.done(id, err != nil && r.letGo == nil && self.book.text(id).isEmpty ? "failed" : "said", why: err?.localizedDescription) }
                self.slotDone(r)
            }
        }
        r.audio.read({ q.append($0) }, end: { q.endAudio() })
    }

    /// iOS 17 and 18.0 on the phone: after a pause the next partial starts over without the earlier words.
    /// When the new partial is not a continuation of the last one, keep the last one in front of it.
    private func heardSF(_ id: Double, _ r: Rec, _ s: String) {
        let last = r.last.lowercased(), now = s.lowercased()
        if !r.last.isEmpty, !now.hasPrefix(String(last.prefix(max(1, min(last.count, 6))))), now.count < last.count {
            r.kept = OmaSpeechPlugin.join([r.kept, r.last])
        }
        r.last = s
        heard(id, OmaSpeechPlugin.join([r.kept, s]))
    }

    private func heard(_ id: Double, _ s: String) {
        guard recs[id] != nil, book.heard(id, s) else { return }
        notifyListeners("partial", data: id > 0 ? ["id": id, "text": s] : ["text": s])
    }

    /// Closes what is left of a take's recognizer. Its slot comes back when it is really closed, or after 4 s if it hangs.
    private func close(_ r: Rec) {
        guard r.slotOpen else { return }
        r.task?.cancel()
        #if compiler(>=6.2)
        if #available(iOS 26.0, *), let d = r.dictation as? OmaDictation { Task { await d.cancel() } }
        #endif
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.closeWait) { [weak self] in
            if r.slotOpen { OmaHomeLog.add("talk: a recognizer didn't close in time"); self?.slotDone(r) }
        }
    }

    // MARK: the mic stays awake a little

    private func coolLater() {
        if book.micNeeded { return }
        warmth += 1; let w = warmth
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.warmFor) { [weak self] in
            if let self, self.warmth == w, !self.book.micNeeded { self.mic.off() }
        }
    }

    /// Answers on the main thread.
    private func askPermissions(_ answer: @escaping (String?) -> Void) {
        let done: (String?) -> Void = { why in if Thread.isMainThread { answer(why) } else { DispatchQueue.main.async { answer(why) } } }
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

/// The audio session, the engine and the one tap. Turning it on and off happens on its own queue, never on the main
/// thread. Every buffer goes to the take being said, or into the 0.4 s kept for the next one.
final class OmaMic {
    /// The mic has the sound session: OmaAwake keeps its hands off.
    static var awake = false
    var onLevel: ((Double) -> Void)?
    private let queue = DispatchQueue(label: "omahome.mic", qos: .userInteractive)
    private var engine = AVAudioEngine()                        // queue only
    private var sessionOn = false                               // queue only
    private var watcher: NSObjectProtocol?

    private let lock = NSLock()                                 // the four below: also the audio thread
    private var ring: [AVAudioPCMBuffer] = []
    private var ringFrames: AVAudioFrameCount = 0
    private var sink: OmaTakeAudio<AVAudioPCMBuffer>?
    private var lastLevel: CFTimeInterval = 0

    /// This take gets the kept 0.4 s and then everything live. The one before it gets nothing more.
    func attach(_ a: OmaTakeAudio<AVAudioPCMBuffer>) {
        lock.lock(); defer { lock.unlock() }
        for b in ring { a.add(b) }
        ring = []; ringFrames = 0; sink = a
    }
    func detach(_ a: OmaTakeAudio<AVAudioPCMBuffer>) { lock.lock(); if sink === a { sink = nil }; lock.unlock() }

    /// Wakes the session and the mic; does nothing when they are awake. Answers on the mic's queue.
    func on(_ done: @escaping (String?) -> Void) {
        queue.async { [self] in
            do {
                if !sessionOn {
                    let s = AVAudioSession.sharedInstance()
                    // mix, not duck: the mic stays awake between lines and music must not stay quiet that long. The phone's
                    // own mic, with sound still going to headphones
                    try s.setCategory(.playAndRecord, mode: .measurement, options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP])
                    try? s.setAllowHapticsAndSystemSoundsDuringRecording(true)
                    try s.setActive(true)
                    sessionOn = true; OmaMic.awake = true
                    // a fresh engine each time the sound wakes: one made while the sound was play-only (the silence that
                    // waits for alerts) keeps an empty mic, and every hold after it failed (2026-12-15, "no microphone right now" x7)
                    if !engine.isRunning { engine.inputNode.removeTap(onBus: 0); engine = AVAudioEngine() }
                }
                if !engine.isRunning {
                    do { try startEngine() } catch {
                        // still empty: the iPhone may be a moment behind (back from the background); a new engine, once more
                        engine.inputNode.removeTap(onBus: 0); engine = AVAudioEngine()
                        Thread.sleep(forTimeInterval: 0.25)                // the mic's own queue, never the main thread
                        try startEngine()
                    }
                }
                done(nil)
            } catch { shut(); done("the microphone didn't start: \(error.localizedDescription)") }
        }
    }
    func off() { queue.async { self.shut() } }
    /// iOS restarted its audio: the old engine is dead.
    func rebuild() { queue.async { self.shut(); self.engine = AVAudioEngine() } }

    private func startEngine() throws {
        let input = engine.inputNode
        input.removeTap(onBus: 0)
        let fmt = input.outputFormat(forBus: 0)
        guard fmt.sampleRate > 0, fmt.channelCount > 0 else {       // installing a tap on an empty format would crash the app
            throw NSError(domain: "OmaSpeech", code: 2, userInfo: [NSLocalizedDescriptionKey: "no microphone right now"])
        }
        input.installTap(onBus: 0, bufferSize: 1024, format: fmt) { [weak self] buf, _ in self?.heard(buf) }
        engine.prepare()
        try engine.start()
        if watcher == nil {
            // headphones in or out: the engine stops itself; start it again with the new format and the take goes on
            watcher = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: nil) { [weak self] _ in
                self?.queue.async { if let self, self.sessionOn, !self.engine.isRunning { try? self.startEngine() } }
            }
        }
    }

    private func shut() {
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        lock.lock(); ring = []; ringFrames = 0; lock.unlock()
        if sessionOn {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            sessionOn = false; OmaMic.awake = false
        }
    }

    private func heard(_ buf: AVAudioPCMBuffer) {                   // the audio thread
        guard let b = OmaMic.copy(buf) else { return }
        let now = CACurrentMediaTime()
        if now - lastLevel >= 0.05, let db = OmaMic.dbfs(b) { lastLevel = now; onLevel?(db) }
        lock.lock(); defer { lock.unlock() }
        if let s = sink { s.add(b); return }
        ring.append(b); ringFrames += b.frameLength
        let keep = AVAudioFrameCount(b.format.sampleRate * 0.4)
        while ringFrames - (ring.first?.frameLength ?? 0) >= keep, ring.count > 1 { ringFrames -= ring.removeFirst().frameLength }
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
            lock.withLock { _model = config; if building == version { building = nil } }
            UserDefaults.standard.set(version, forKey: "omahome.words.version")
            // older versions' models go
            for old in (try? fm.contentsOfDirectory(at: dir.deletingLastPathComponent(), includingPropertiesForKeys: nil)) ?? [] where old.lastPathComponent != version {
                try? fm.removeItem(at: old)
            }
            OmaHomeLog.add(String(format: "words model %@ built: %d phrases, %.0f s", version, seen.count, Date().timeIntervalSince(t0)))
        } catch {
            lock.withLock { if building == version { building = nil } }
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
