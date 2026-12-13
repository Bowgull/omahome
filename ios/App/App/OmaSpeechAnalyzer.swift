// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0. If a copy of the MPL was not
// distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.
//
// Adapted from @capgo/capacitor-speech-recognition (SpeechAnalyzerRecognitionSession.swift): the model install,
// the locale reservation and the buffer conversion. Changed for OmaHome: DictationTranscriber only, word hints and a
// custom language model, the whole text so far on every result, one analyzer per take reading the take's own audio,
// the model kept loaded between takes, and every way out closes the analyzer (iOS allows only a few at once).

import AVFoundation
import Foundation
import Speech

#if compiler(>=6.2)

/// iOS 26: SpeechAnalyzer + DictationTranscriber, the one new module that listens to word hints and a custom model.
@available(iOS 26.0, *)
final class OmaDictation: @unchecked Sendable {
    /// The whole text so far (finished parts + the current guess), on every result.
    var onText: ((String) -> Void)?

    private let lock = NSLock()
    private var analyzer: SpeechAnalyzer?
    private var converter: AVAudioConverter?
    private var results: Task<Void, Never>?
    private var finals: [String] = []
    private var guess = ""
    private var cancelled = false
    private static var modelReady = false        // asked once per launch, not on every press

    private static var options: SpeechAnalyzer.Options { SpeechAnalyzer.Options(priority: .userInitiated, modelRetention: .processLifetime) }

    static func supported(_ locale: Locale) async -> Bool {
        let want = locale.identifier(.bcp47)
        return await DictationTranscriber.supportedLocales.contains { $0.identifier(.bcp47) == want }
    }

    /// Downloads the on-phone model if it isn't there yet and keeps the locale reserved for this app.
    static func ensureModel(_ locale: Locale) async throws {
        if modelReady { return }
        let want = locale.identifier(.bcp47)
        let probe = DictationTranscriber(locale: locale, preset: .progressiveShortDictation)
        if !(await DictationTranscriber.installedLocales.contains { $0.identifier(.bcp47) == want }),
           let req = try await AssetInventory.assetInstallationRequest(supporting: [probe]) {
            try await req.downloadAndInstall()
        }
        if !(await AssetInventory.reservedLocales.contains { $0.identifier(.bcp47) == want }) {
            try await AssetInventory.reserve(locale: locale)
        }
        modelReady = true
    }

    private static func transcriber(_ locale: Locale, _ model: SFSpeechLanguageModel.Configuration?) -> DictationTranscriber {
        var hintsSet: Set<DictationTranscriber.ContentHint> = [.shortForm]
        if let model { hintsSet.insert(.customizedLanguage(modelConfiguration: model)) }
        return DictationTranscriber(locale: locale, contentHints: hintsSet, transcriptionOptions: [],
                                    reportingOptions: [.volatileResults], attributeOptions: [])
    }

    /// Loads the model before the first press, so that press isn't the slow one.
    static func warmUp(_ locale: Locale, model: SFSpeechLanguageModel.Configuration?) async {
        do {
            try await ensureModel(locale)
            let t = transcriber(locale, model), a = SpeechAnalyzer(modules: [t], options: options)
            try await a.prepareToAnalyze(in: await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [t]))
            await a.cancelAndFinishNow()
        } catch { OmaHomeLog.add("talk: warm-up failed: \(error.localizedDescription)") }
    }

    /// The whole take: sets up, reads the take's audio until it ends, and returns when the last words are settled.
    /// Always closes its analyzer, also when it throws.
    func run(audio: OmaTakeAudio<AVAudioPCMBuffer>, locale: Locale, hints: [String], model: SFSpeechLanguageModel.Configuration?) async throws {
        try await Self.ensureModel(locale)
        let t = Self.transcriber(locale, model), a = SpeechAnalyzer(modules: [t], options: Self.options)
        if lock.withLock({ analyzer = a; return cancelled }) { await a.cancelAndFinishNow(); throw CancellationError() }
        do {
            if !hints.isEmpty {
                let ctx = AnalysisContext()
                ctx.contextualStrings[.general] = Array(hints.prefix(100))
                try await a.setContext(ctx)
            }
            guard let fmt = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [t]) else {
                throw NSError(domain: "OmaSpeech", code: 1, userInfo: [NSLocalizedDescriptionKey: "no audio format for the analyzer"])
            }
            let (stream, input) = AsyncStream<AnalyzerInput>.makeStream()
            let (ended, endNow) = AsyncStream<Void>.makeStream()
            let reading = Task { [weak self] in
                do {
                    for try await r in t.results {
                        guard let self else { return }
                        let s = String(r.text.characters)
                        let whole: String = self.lock.withLock {
                            if r.isFinal { self.finals.append(s); self.guess = "" } else { self.guess = s }
                            return OmaSpeechPlugin.join(self.finals + [self.guess])
                        }
                        self.onText?(whole)
                    }
                } catch { OmaHomeLog.add("talk: results stopped: \(error.localizedDescription)") }
            }
            lock.withLock { results = reading }
            try await a.start(inputSequence: stream)
            // what was said so far, then the rest, then the end, always in that order
            audio.read({ [self] b in if let i = convert(b, to: fmt) { input.yield(i) } }, end: { input.finish(); endNow.finish() })
            for await _ in ended {}
            if lock.withLock({ cancelled }) { throw CancellationError() }
            try await a.finalizeAndFinishThroughEndOfInput()
            _ = await reading.value
        } catch {
            lock.withLock { results }?.cancel()
            await a.cancelAndFinishNow()
            throw error
        }
    }

    func cancel() async {
        let (a, r) = lock.withLock { cancelled = true; return (analyzer, results) }
        r?.cancel()
        await a?.cancelAndFinishNow()
    }

    private func convert(_ b: AVAudioPCMBuffer, to fmt: AVAudioFormat) -> AnalyzerInput? {
        if b.format == fmt { return AnalyzerInput(buffer: b) }
        if converter == nil || converter?.outputFormat != fmt || converter?.inputFormat != b.format {
            converter = AVAudioConverter(from: b.format, to: fmt); converter?.primeMethod = .none
        }
        guard let conv = converter,
              let out = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount((Double(b.frameLength) * fmt.sampleRate / b.format.sampleRate).rounded(.up)) + 1)
        else { return nil }
        var given = false, err: NSError?
        let status = conv.convert(to: out, error: &err) { _, st in
            if given { st.pointee = .noDataNow; return nil }
            given = true; st.pointee = .haveData; return b
        }
        return status != .error && out.frameLength > 0 ? AnalyzerInput(buffer: out) : nil
    }
}

#endif
