import UIKit
import AVFoundation
import Speech

// The spike's proof for hold-to-talk (PLAN.md "Spike first"): opened by the lock-screen Talk key.
// Hold the big button and talk; the words appear live; let go and it shows the final text and the timings.
// It sends nothing to WoW yet: this only proves the mic, on-phone speech and the speed.
final class TalkTestController: UIViewController {
    private let words = UILabel(), info = UILabel(), button = UIButton(type: .custom), close = UIButton(type: .system)
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var opened = Date(), pressed = Date(), firstWord: Date?
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 0.05, green: 0.035, blue: 0.024, alpha: 0.97)
        words.numberOfLines = 0; words.textAlignment = .center; words.textColor = UIColor(red: 1, green: 0.85, blue: 0.55, alpha: 1)
        words.font = .systemFont(ofSize: 26, weight: .semibold); words.text = "Hold the mic and talk"
        info.numberOfLines = 0; info.textAlignment = .center; info.textColor = UIColor(white: 0.75, alpha: 1); info.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        button.backgroundColor = UIColor(red: 0.91, green: 0.66, blue: 0.24, alpha: 1); button.layer.cornerRadius = 60
        button.setTitle("🎙", for: .normal); button.titleLabel?.font = .systemFont(ofSize: 48)
        button.addTarget(self, action: #selector(down), for: .touchDown)
        button.addTarget(self, action: #selector(up), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        close.setTitle("Close", for: .normal); close.tintColor = UIColor(white: 0.8, alpha: 1)
        close.addTarget(self, action: #selector(done), for: .touchUpInside)
        for v in [words, info, button, close] { v.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(v) }
        NSLayoutConstraint.activate([
            words.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24), words.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),
            words.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 60),
            button.centerXAnchor.constraint(equalTo: view.centerXAnchor), button.widthAnchor.constraint(equalToConstant: 120), button.heightAnchor.constraint(equalToConstant: 120),
            button.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -110),
            info.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24), info.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),
            info.bottomAnchor.constraint(equalTo: button.topAnchor, constant: -24),
            close.centerXAnchor.constraint(equalTo: view.centerXAnchor), close.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -30)])
        opened = Date()
        SFSpeechRecognizer.requestAuthorization { s in DispatchQueue.main.async { if s != .authorized { self.info.text = "Speech isn't allowed (Settings > OmaHome)" } } }
        AVAudioApplication.requestRecordPermission { ok in DispatchQueue.main.async { if !ok { self.info.text = "Microphone isn't allowed (Settings > OmaHome)" } } }
        // warm the mic as the screen opens, so the first word isn't cut off
        try? AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker])
        try? AVAudioSession.sharedInstance().setActive(true)
        info.text = String(format: "ready %.0f ms after opening", Date().timeIntervalSince(opened) * 1000)
    }

    @objc private func down() {
        guard let rec = recognizer, rec.isAvailable else { info.text = "Speech engine not available"; return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        pressed = Date(); firstWord = nil; words.text = "…"
        let r = SFSpeechAudioBufferRecognitionRequest()
        r.shouldReportPartialResults = true
        r.requiresOnDeviceRecognition = rec.supportsOnDeviceRecognition
        r.contextualStrings = ["Orgrimmar", "Undercity", "Silverpine", "Barrens", "RFC", "LFG", "WTS", "WTB", "inv", "omw", "Thrall", "Axe of Orgrimmar"]
        request = r
        let input = engine.inputNode, fmt = input.outputFormat(forBus: 0)
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: fmt) { b, _ in r.append(b) }
        engine.prepare(); try? engine.start()
        task = rec.recognitionTask(with: r) { [weak self] res, err in
            guard let self else { return }
            DispatchQueue.main.async {
                if let res {
                    if self.firstWord == nil { self.firstWord = Date() }
                    self.words.text = res.bestTranscription.formattedString
                    if res.isFinal { self.finish(final: true) }
                }
                if err != nil, self.task != nil { self.finish(final: false) }
            }
        }
        OmaHomeLog.add("talk: on-device \(r.requiresOnDeviceRecognition)")
    }

    private var letGo = Date()
    @objc private func up() {
        letGo = Date()
        engine.stop(); engine.inputNode.removeTap(onBus: 0); request?.endAudio()
        // the "final" result can fail to arrive (research notes): fall back to the last words after 2 s
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in if self?.task != nil { self?.finish(final: false) } }
    }

    private func finish(final: Bool) {
        task?.cancel(); task = nil
        let fw = firstWord.map { String(format: "%.0f", $0.timeIntervalSince(pressed) * 1000) } ?? "-"
        let fin = String(format: "%.0f", Date().timeIntervalSince(letGo) * 1000)
        info.text = "first words \(fw) ms after pressing\ntext done \(fin) ms after letting go\(final ? "" : " (no final, used last words)")\non the phone: \(request?.requiresOnDeviceRecognition == true ? "yes" : "no")"
        OmaHomeLog.add("talk: \"\(words.text ?? "")\" first \(fw) ms, done \(fin) ms")
    }

    @objc private func done() {
        engine.stop(); task?.cancel()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)   // give the music back
        dismiss(animated: true)
    }
}
