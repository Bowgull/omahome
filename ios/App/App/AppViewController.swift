import UIKit
import Capacitor
import WebKit

// OmaHome's window: Aang's remote page in a Capacitor web view, plus what only an app can do.
// First run asks for the pairing link (the same /pair/... link the web app used), keeps it in the Keychain,
// and opens the remote. The lock-screen Talk key opens omahome://talk, which lands here in the talk test.
extension Notification.Name { static let omahomeTalk = Notification.Name("OmaHomeTalk") }

class AppViewController: CAPBridgeViewController {
    private var openedRemote = false
    static var pendingTalk = false

    override func viewDidLoad() {
        super.viewDidLoad()
        NotificationCenter.default.addObserver(self, selector: #selector(talk), name: .omahomeTalk, object: nil)
        // a three-finger long press anywhere shows the spike's log (lock-screen taps, timings)
        let lp = UILongPressGestureRecognizer(target: self, action: #selector(showLog(_:)))
        lp.numberOfTouchesRequired = 3; lp.minimumPressDuration = 0.6
        view.addGestureRecognizer(lp)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if OmaHomeStore.base == nil || OmaHomeStore.key == nil { askForPairing(); return }
        openRemote()
        OmaHomeLive.ensure()
        if AppViewController.pendingTalk { AppViewController.pendingTalk = false; talk() }
    }

    private func openRemote() {
        guard !openedRemote, let b = OmaHomeStore.base, let k = OmaHomeStore.key, let wv = webView else { return }
        openedRemote = true
        // /pair/<key> sets the remote's cookie on this web view, then the page is the remote itself
        wv.load(URLRequest(url: URL(string: "\(b)/pair/\(k)")!))
        OmaHomeLog.add("opened the remote")
    }

    private func askForPairing() {
        guard presentedViewController == nil else { return }
        let a = UIAlertController(title: "Pair OmaHome", message: "Paste the pairing link from Aang (it ends in /pair/…).", preferredStyle: .alert)
        a.addTextField { t in t.placeholder = "http://…/pair/…"; t.keyboardType = .URL; t.autocorrectionType = .no; t.autocapitalizationType = .none }
        a.addAction(UIAlertAction(title: "Pair", style: .default) { [weak self] _ in
            guard let s = a.textFields?.first?.text, let p = OmaHomeStore.parse(pairLink: s) else { self?.askForPairing(); return }
            OmaHomeStore.set(p.base, for: "base"); OmaHomeStore.set(p.key, for: "key")
            OmaHomeLog.add("paired")
            self?.openRemote(); OmaHomeLive.ensure()
        })
        present(a, animated: true)
    }

    @objc func talk() {
        guard presentedViewController == nil else { return }
        OmaHomeLog.add("talk opened")
        let t = TalkTestController(); t.modalPresentationStyle = .overFullScreen
        present(t, animated: false)
    }

    @objc private func showLog(_ g: UILongPressGestureRecognizer) {
        guard g.state == .began, presentedViewController == nil else { return }
        let a = UIAlertController(title: "OmaHome log", message: OmaHomeLog.lines.suffix(20).joined(separator: "\n"), preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "Re-pair", style: .destructive) { [weak self] _ in
            OmaHomeStore.set("", for: "key"); OmaHomeStore.set("", for: "base"); self?.openedRemote = false; self?.askForPairing() })
        a.addAction(UIAlertAction(title: "OK", style: .cancel))
        present(a, animated: true)
    }
}
