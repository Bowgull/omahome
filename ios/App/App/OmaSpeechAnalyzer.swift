// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0. If a copy of the MPL was not
// distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.
//
// Adapted from @capgo/capacitor-speech-recognition (SpeechAnalyzerRecognitionSession.swift): the model install,
// the locale reservation and the buffer conversion. Changed for OmaHome: DictationTranscriber only, word hints and a
// custom language model, the whole text so far on every result, buffers fed from OmaSpeech's own mic tap.

import AVFoundation
import Foundation
import Speech

#if compiler(>=6.2)

/// iOS 26: SpeechAnalyzer + DictationTranscriber, the one new module that listens to word hints and a custom model.
@available(iOS 26.0, *)
final class OmaDictation {
    /// The whole text so far (finished parts + the current guess), on every result.
    var onText: ((String) -> Void)?

    private let lock = NSLock()
    private var analyzer: SpeechAnalyzer?
    private var transcriber: DictationTranscriber?
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var format: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var waiting: [AVAudioPCMBuffer] = []      // mic audio that came before the analyzer knew its format
    private var results: Task<Void, Never>?
    private var finals: [String] = []
    private var guess = ""
    private var closed = false

    static func supported(_ locale: Locale) async -> Bool {
        let want = locale.identifier(.bcp47)
        return await DictationTranscriber.supportedLocales.contains { $0.identifier(.bcp47) == want }
    }

    /// Downloads the on-phone model if it isn't there yet and keeps the locale reserved for this app.
    static func ensureModel(_ locale: Locale) async throws {
        let want = locale.identifier(.bcp47)
        let probe = DictationTranscriber(locale: locale, preset: .progressiveShortDictation)
        if !(await DictationTranscriber.installedLocales.contains { $0.identifier(.bcp47) == want }),
           let req = try await AssetInventory.assetInstallationRequest(supporting: [probe]) {
            try await req.downloadAndInstall()
        }
        if !(await AssetInventory.reservedLocales.contains { $0.identifier(.bcp47) == want }) {
            try await AssetInventory.reserve(locale: locale)
        }
    }

    func start(locale: Locale, hints: [String], model: SFSpeechLanguageModel.Configuration?) async throws {
        try await Self.ensureModel(locale)
        var hintsSet: Set<DictationTranscriber.ContentHint> = [.shortForm]
        if let model { hintsSet.insert(.customizedLanguage(modelConfiguration: model)) }
        let t = DictationTranscriber(locale: locale, contentHints: hintsSet, transcriptionOptions: [],
                                     reportingOptions: [.volatileResults], attributeOptions: [])
        let a = SpeechAnalyzer(modules: [t])
        if !hints.isEmpty {
            let ctx = AnalysisContext()
            ctx.contextualStrings[.general] = Array(hints.prefix(100))
            try await a.setContext(ctx)
        }
        guard let fmt = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [t]) else {
            throw NSError(domain: "OmaSpeech", code: 1, userInfo: [NSLocalizedDescriptionKey: "no audio format for the analyzer"])
        }
        let (stream, cont) = AsyncStream<AnalyzerInput>.makeStream()
        results = Task { [weak self] in
            do {
                for try await r in t.results {
                    guard let self else { return }
                    let s = String(r.text.characters)
                    let whole: String = self.lock.withLock {
                        if r.isFinal { self.finals.append(s); self.guess = "" } else { self.guess = s }
                        return OmaDictation.join(self.finals + [self.guess])
                    }
                    self.onText?(whole)
                }
            } catch { /* the plugin keeps the last text it had */ }
        }
        try await a.start(inputSequence: stream)
        let early: [AVAudioPCMBuffer]? = lock.withLock {
            analyzer = a; transcriber = t; format = fmt
            if closed { return nil }
            input = cont
            defer { waiting = [] }
            return waiting
        }
        guard let early else { cont.finish(); return }
        for b in early { push(b) }
    }

    /// From the mic tap's thread. The buffer is already a copy.
    func feed(_ b: AVAudioPCMBuffer) {
        lock.lock()
        if closed { lock.unlock(); return }
        if input == nil { waiting.append(b); lock.unlock(); return }
        lock.unlock()
        push(b)
    }

    private func push(_ b: AVAudioPCMBuffer) {
        lock.lock(); defer { lock.unlock() }
        guard let fmt = format, let input else { return }
        if b.format == fmt { input.yield(AnalyzerInput(buffer: b)); return }
        if converter == nil || converter?.outputFormat != fmt || converter?.inputFormat != b.format {
            converter = AVAudioConverter(from: b.format, to: fmt); converter?.primeMethod = .none
        }
        guard let conv = converter,
              let out = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount((Double(b.frameLength) * fmt.sampleRate / b.format.sampleRate).rounded(.up)) + 1)
        else { return }
        var given = false, err: NSError?
        let status = conv.convert(to: out, error: &err) { _, st in
            if given { st.pointee = .noDataNow; return nil }
            given = true; st.pointee = .haveData; return b
        }
        if status != .error, out.frameLength > 0 { input.yield(AnalyzerInput(buffer: out)) }
    }

    /// Let go: no more audio, finish the last words. Returns when the analyzer is done (the plugin stops waiting at 2 s).
    func finish() async {
        let (i, a) = close()
        i?.finish()
        do { try await a?.finalizeAndFinishThroughEndOfInput() } catch { await a?.cancelAndFinishNow() }
        _ = await results?.value
    }

    func cancel() async {
        let (i, a) = close()
        i?.finish(); results?.cancel()
        await a?.cancelAndFinishNow()
    }

    private func close() -> (AsyncStream<AnalyzerInput>.Continuation?, SpeechAnalyzer?) {
        lock.withLock { closed = true; defer { input = nil }; return (input, analyzer) }
    }

    static func join(_ parts: [String]) -> String {
        parts.joined(separator: " ").split(whereSeparator: { $0 == " " || $0 == "\n" }).joined(separator: " ")
    }
}

#endif
