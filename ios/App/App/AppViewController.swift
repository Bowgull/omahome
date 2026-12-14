import UIKit
import Capacitor
import WebKit

// OmaHome's window: the remote page in a Capacitor web view, plus what only an app can do.
// Since 2026-12-11 the page is served by Omashu itself (the couch laptop), not Aang on the Mac: the phone talks straight
// to the laptop on home Wi-Fi. First run asks for the pairing link, keeps it in the Keychain, and opens the remote.
// When the laptop doesn't answer (away from home, laptop off or asleep) a plain screen says so and keeps trying.
// The page does the talking screen; OmaSpeech, OmaMouse and OmaApp are registered here.

class AppViewController: CAPBridgeViewController {
    private var openedRemote = false
    private var probing = false
    private var retry: Timer?
    private lazy var away = AwayView()

    override func capacitorDidLoad() {
        bridge?.registerPluginInstance(OmaSpeechPlugin())
        bridge?.registerPluginInstance(OmaMousePlugin())
        bridge?.registerPluginInstance(OmaAppPlugin())
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        // a three-finger long press anywhere shows the log (lock-screen taps, talk timings, re-pair)
        let lp = UILongPressGestureRecognizer(target: self, action: #selector(showLog(_:)))
        lp.numberOfTouchesRequired = 3; lp.minimumPressDuration = 0.6
        view.addGestureRecognizer(lp)
        away.onTry = { [weak self] in self?.check() }
        NotificationCenter.default.addObserver(self, selector: #selector(cameBack), name: UIApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(wentAway), name: UIApplication.didEnterBackgroundNotification, object: nil)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if OmaHomeStore.base == nil || OmaHomeStore.key == nil || OmaHomeStore.base == "" { askForPairing(); return }
        check()
    }

    @objc private func cameBack() { if OmaHomeStore.base?.isEmpty == false { check() } }
    @objc private func wentAway() { retry?.invalidate(); retry = nil }

    /// Is Omashu there? Its home-screen icon answers without the pairing cookie (home Wi-Fi only), so it is the knock.
    private func check() {
        guard !probing, let b = OmaHomeStore.base, !b.isEmpty, let u = URL(string: b + "/fire-icon-180.png") else { return }
        probing = true; away.trying(true)
        var r = URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 3)
        r.httpMethod = "GET"
        URLSession.shared.dataTask(with: r) { [weak self] _, resp, _ in
            let up = (resp as? HTTPURLResponse)?.statusCode == 200
            DispatchQueue.main.async { self?.probing = false; self?.answered(up) }
        }.resume()
    }

    private func answered(_ up: Bool) {
        away.trying(false)
        if up {
            retry?.invalidate(); retry = nil
            if away.superview != nil { OmaHomeLog.add("Omashu answered"); away.removeFromSuperview() }
            openRemote()
            return
        }
        if away.superview == nil { OmaHomeLog.add("Omashu not answering"); away.frame = view.bounds; away.autoresizingMask = [.flexibleWidth, .flexibleHeight]; view.addSubview(away) }
        // try again every 5 s while the app is open; nothing runs in the background
        if retry == nil, UIApplication.shared.applicationState == .active {
            retry = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.check() }
        }
    }

    private func openRemote() {
        guard !openedRemote, let b = OmaHomeStore.base, let k = OmaHomeStore.key, let wv = webView else { return }
        openedRemote = true
        // /pair/<key> sets the remote's cookie on this web view, then the page is the remote itself
        wv.load(URLRequest(url: URL(string: "\(b)/pair/\(k)")!))
        OmaHomeLog.add("opened the remote")
        Task { await OmaAlerts.shared.askOnce() }
    }

    private func askForPairing() {
        guard presentedViewController == nil else { return }
        let a = UIAlertController(title: "Pair OmaHome", message: "Paste the pairing link for Omashu (it ends in /pair/…).", preferredStyle: .alert)
        a.addTextField { t in t.placeholder = "http://…:47880/pair/…"; t.keyboardType = .URL; t.autocorrectionType = .no; t.autocapitalizationType = .none }
        a.addAction(UIAlertAction(title: "Pair", style: .default) { [weak self] _ in
            guard let s = a.textFields?.first?.text, let p = OmaHomeStore.parse(pairLink: s) else { self?.askForPairing(); return }
            OmaHomeStore.set(p.base, for: "base"); OmaHomeStore.set(p.key, for: "key")
            OmaHomeLog.add("paired")
            self?.check()
        })
        present(a, animated: true)
    }

    @objc private func showLog(_ g: UILongPressGestureRecognizer) {
        guard g.state == .began, presentedViewController == nil else { return }
        let a = UIAlertController(title: "OmaHome log", message: OmaHomeLog.lines.suffix(20).joined(separator: "\n"), preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "Re-pair", style: .destructive) { [weak self] _ in
            OmaHomeStore.set("", for: "key"); OmaHomeStore.set("", for: "base"); self?.openedRemote = false
            self?.retry?.invalidate(); self?.retry = nil; self?.away.removeFromSuperview(); self?.askForPairing() })
        a.addAction(UIAlertAction(title: "OK", style: .cancel))
        present(a, animated: true)
    }
}

/// The "not home" screen: plain words on the app's dark, and one key to try right now.
final class AwayView: UIView {
    var onTry: (() -> Void)?
    private let note = UILabel()
    private let key = UIButton(type: .system)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(red: 4/255, green: 6/255, blue: 10/255, alpha: 1)
        let ink = UIColor(red: 240/255, green: 226/255, blue: 191/255, alpha: 1)
        let title = UILabel()
        title.text = "Omashu isn’t answering"
        title.font = .systemFont(ofSize: 22, weight: .bold); title.textColor = ink; title.textAlignment = .center
        let body = UILabel()
        body.text = "OmaHome works at home, on the Wi-Fi, while the laptop is awake.\nIf you’re home, wake the laptop and this opens by itself."
        body.font = .systemFont(ofSize: 16, weight: .medium); body.textColor = ink.withAlphaComponent(0.8)
        body.numberOfLines = 0; body.textAlignment = .center
        note.font = .systemFont(ofSize: 13, weight: .medium); note.textColor = ink.withAlphaComponent(0.5); note.textAlignment = .center
        note.text = "Trying every few seconds"
        key.setTitle("Try now", for: .normal)
        key.titleLabel?.font = .systemFont(ofSize: 17, weight: .semibold)
        key.setTitleColor(UIColor(red: 4/255, green: 6/255, blue: 10/255, alpha: 1), for: .normal)
        key.backgroundColor = ink; key.layer.cornerRadius = 12
        key.contentEdgeInsets = UIEdgeInsets(top: 12, left: 28, bottom: 12, right: 28)
        key.addTarget(self, action: #selector(tapped), for: .touchUpInside)
        let stack = UIStackView(arrangedSubviews: [title, body, key, note])
        stack.axis = .vertical; stack.alignment = .center; stack.spacing = 18
        stack.setCustomSpacing(28, after: body)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -28),
            body.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        accessibilityViewIsModal = true
    }
    required init?(coder: NSCoder) { fatalError("not from a storyboard") }

    func trying(_ on: Bool) { key.isEnabled = !on; key.alpha = on ? 0.5 : 1; note.text = on ? "Knocking…" : "Trying every few seconds" }
    @objc private func tapped() { UIImpactFeedbackGenerator(style: .light).impactOccurred(); onTry?() }
}
