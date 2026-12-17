import AVFoundation
import UIKit
import UserNotifications

// Alerts on the lock screen without Apple's paid push (sheet 116, 2026-12-14). Omashu keeps the alerts; this app waits
// on GET /api/omahome/next for the next one and shows it itself. iOS freezes an app soon after it leaves the screen, so
// while it waits there OmaAwake plays silence, mixed under his music. Home Wi-Fi only. When WoW has been closed for half
// an hour, or the laptop hasn't answered for ten minutes, it lets go and iOS may freeze it until he opens the app again.
final class OmaAlerts: NSObject, UNUserNotificationCenterDelegate {
    static let shared = OmaAlerts()

    private struct Alert: Decodable {
        let id: Double; let kind: String; let title: String; let body: String; let path: String
        let name: String?; let cls: String?; let reply: Bool?; let held: Held?
    }
    /// What holding it open shows and sends (sheet 133). The laptop writes all of it.
    struct Held: Decodable { let look: String; let panel: Panel; let asks: [String: Ask]? }
    struct Panel: Decodable { let name: String; let tag: String?; let col: String?; let line: String; let pic: String? }
    struct Ask: Codable { let to: String?; let act: String?; let name: String?; let num: Int?; let text: String? }
    private struct Answer: Decodable { let last: Double; let wow: Bool; let alerts: [Alert]; let card: OmaCard.Says? }

    private let center = UNUserNotificationCenter.current()
    private let net: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 40                     // the laptop holds a question for 25 s
        c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }()
    private var loop: Task<Void, Never>?
    // main thread only
    private var idleSince: Date?
    private var awaySince: Date?
    private var gaveUp = false

    /// From didFinishLaunching: a tap or a button can be what starts the app, so the delegate is set before anything else.
    func start() {
        center.delegate = self
        let reply = UNTextInputNotificationAction(identifier: "reply", title: "Reply", options: [], icon: .init(templateImageName: "act-reply"),
                                                  textInputButtonTitle: "Send", textInputPlaceholder: "Message")
        func key(_ id: String, _ title: String, opens: Bool = false) -> UNNotificationAction {
            UNNotificationAction(identifier: id, title: title, options: opens ? [.foreground] : [], icon: .init(templateImageName: "act-\(id)"))
        }
        func kind(_ id: String, _ keys: [UNNotificationAction]) -> UNNotificationCategory { UNNotificationCategory(identifier: id, actions: keys, intentIdentifiers: []) }
        let talk = key("talk", "Talk", opens: true), sec = key("sec", "One sec")
        center.setNotificationCategories([
            kind("whisper", [talk, reply, sec, key("invite", "Invite")]),
            kind("whisper-look", [talk]),                      // only half a name: nothing to send to
            kind("party", [talk, reply, sec, key("way", "On my way")]),
            kind("guild", [talk, reply, key("grats", "Grats")]),
            kind("sold", [key("gold", "See my gold", opens: true)]),
            kind("level", [key("tal", "See talents", opens: true), key("guild", "Tell guild")]),
            kind("attack", [talk, key("help", "Need help"), key("many", "How many?"), key("guild", "Ask guild")]),
            // the quiet card (sheet 140); told when he swipes it away, so it stays away
            UNNotificationCategory(identifier: "card", actions: [key("wave", "Wave"), key("salute", "Salute"), key("bow", "Bow"), key("laugh", "Laugh"), key("reload", "Reload")], intentIdentifiers: [], options: .customDismissAction),
        ])
        let c = NotificationCenter.default
        c.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.front() }
        c.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.leaving() }
        c.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in self?.left() }
        // iOS says this about ten seconds after the phone locks (with a passcode): unlocking slid the card out of sight, so it goes back
        c.addObserver(forName: UIApplication.protectedDataWillBecomeUnavailableNotification, object: nil, queue: .main) { _ in Task { @MainActor in await OmaCard.shared.put("locked") } }
        #if targetEnvironment(simulator)                     // a pretend iPhone has no passcode, so it never says the above
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), nil, { _, _, _, _, _ in Task { @MainActor in await OmaCard.shared.put("locked") } },
                                        "com.apple.springboard.lockcomplete" as CFString, nil, .deliverImmediately)
        #endif
        c.addObserver(forName: UIApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in self?.center.removeDeliveredNotifications(withIdentifiers: [OmaCard.id]) }
        loop = Task { [weak self] in while !Task.isCancelled { guard let self else { return }; await self.turn() } }
    }

    // MARK: may we

    private func status() async -> UNAuthorizationStatus { await center.notificationSettings().authorizationStatus }
    func state() async -> String {
        switch await status() {
        case .notDetermined: return "ask"
        case .denied: return "off"
        default: return "on"
        }
    }
    /// Asks once, the first time the remote opens.
    func askOnce() async {
        guard await status() == .notDetermined else { return }
        let ok = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        OmaHomeLog.add("alerts \(ok ? "allowed" : "not allowed")")
    }
    /// The gold bar in Settings: ask if he never answered, else the iPhone's own page for this app.
    func turnOn() async -> String {
        if await status() == .notDetermined { await askOnce() } else if await status() == .denied, let u = URL(string: UIApplication.openNotificationSettingsURLString) {
            await MainActor.run { UIApplication.shared.open(u) }
        }
        return await state()
    }

    // MARK: on screen, off screen

    private func front() {
        OmaAwake.shared.stop()
        idleSince = nil; awaySince = nil; gaveUp = false
        Task { @MainActor in OmaCard.shared.front() }
        center.removeAllDeliveredNotifications()             // he is here now
    }
    /// Still in front for a moment: the best time to start the silence. Not while the mic is open (its permission question lands here too).
    private func leaving() { if !OmaMic.awake { hold() } }
    private func left() {
        // the mic lets go of the sound a moment after this; look again until the silence really plays
        var bg = UIBackgroundTaskIdentifier.invalid
        let done = { if bg != .invalid { UIApplication.shared.endBackgroundTask(bg); bg = .invalid } }
        bg = UIApplication.shared.beginBackgroundTask(withName: "alerts") { done() }
        Task { @MainActor in
            for wait in [0.4, 1.0, 3.0] as [Double] {
                try? await Task.sleep(nanoseconds: UInt64(wait * 1e9))
                if UIApplication.shared.applicationState != .background { break }
                self.hold()
                if wait == 0.4 { await OmaCard.shared.put("left") }
            }
            OmaHomeLog.add(OmaAwake.shared.on ? "waiting for alerts" : "not waiting for alerts: \(OmaAwake.shared.why ?? "off")")
            done()
        }
    }
    private func hold() {
        guard !gaveUp else { return }
        Task { @MainActor in
            guard await self.status() == .authorized, UIApplication.shared.applicationState != .active, !self.gaveUp else { return }
            OmaAwake.shared.play()
        }
    }

    // MARK: the wait

    private var cursor: Double {
        get { UserDefaults.standard.double(forKey: "omahome.alerts.last") }
        set { UserDefaults.standard.set(newValue, forKey: "omahome.alerts.last") }
    }

    private func turn() async {
        guard let b = OmaHomeStore.base, !b.isEmpty, let k = OmaHomeStore.key, !k.isEmpty, await status() == .authorized else { await nap(5); return }
        let asked = cursor
        let card = await OmaCard.shared.rev
        guard let a = await ask(b, k, after: asked, card: card) else { await tired(away: true, wow: false); await nap(5); return }
        if a.last > asked || asked == 0 { cursor = a.last }
        await tired(away: false, wow: a.wow)
        await OmaCard.shared.show(a.wow ? a.card : nil)
        for x in a.alerts { await show(x) }
        if a.alerts.isEmpty && asked == 0 { return }
        if a.alerts.isEmpty { await nap(0.2) }
    }
    private func nap(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }

    private func ask(_ base: String, _ key: String, after: Double, card: String) async -> Answer? {
        guard let u = URL(string: "\(base)/api/omahome/next?after=\(String(format: "%.0f", after))&card=\(card)") else { return nil }
        var r = URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 40)
        r.setValue("omashu=\(key)", forHTTPHeaderField: "Cookie")
        guard let (d, resp) = try? await net.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(Answer.self, from: d)
    }

    /// Nothing to wait for any more: stop the silence so the battery gets its rest. Otherwise see that it still plays.
    @MainActor private func tired(away: Bool, wow: Bool) {
        let now = Date()
        awaySince = away ? (awaySince ?? now) : nil
        idleSince = wow ? nil : (idleSince ?? now)
        guard UIApplication.shared.applicationState == .background else { return }
        let gone = awaySince.map { now.timeIntervalSince($0) > 600 } ?? false, closed = idleSince.map { now.timeIntervalSince($0) > 1800 } ?? false
        if gone || closed {
            if !gaveUp { OmaHomeLog.add(gone ? "laptop gone: no longer waiting" : "WoW closed: no longer waiting") }
            gaveUp = true; OmaAwake.shared.stop()
            Task { @MainActor in await OmaCard.shared.end() }   // nobody keeps it right any more
        } else { hold() }
    }

    // MARK: showing one

    private func show(_ a: Alert) async {
        if await MainActor.run(body: { UIApplication.shared.applicationState == .active }) { return }   // it is on screen already
        let c = UNMutableNotificationContent()
        c.title = a.title; c.body = a.body
        c.sound = UNNotificationSound(named: UNNotificationSoundName("oma-chime.wav"))
        c.threadIdentifier = a.kind == "other" ? "omahome" : a.path
        var info: [String: Any] = ["path": a.path, "name": a.name ?? "", "cls": a.cls ?? "", "said": a.body]
        if let h = a.held {
            c.categoryIdentifier = h.look == "whisper" && a.reply != true ? "whisper-look" : h.look
            // the first picture is the small one iOS shows; the other goes on the wood
            if let k = icon(h.look), let at = try? UNNotificationAttachment(identifier: "kind", url: k) { c.attachments.append(at) }
            await dress(c, h, &info)
        }
        c.userInfo = info
        do { try await center.add(UNNotificationRequest(identifier: "oma-\(String(format: "%.0f", a.id))", content: c, trigger: nil)) }
        catch { OmaHomeLog.add("an alert didn't show: \(error.localizedDescription)") }
    }

    /// What the wood panel needs (WhisperViewController reads it) and what each button sends. `small`: iOS may show the picture beside the words too.
    func dress(_ c: UNMutableNotificationContent, _ h: Held, _ info: inout [String: Any], small: Bool = true) async {
        info["look"] = h.look; info["pname"] = h.panel.name; info["tag"] = h.panel.tag ?? ""; info["col"] = h.panel.col ?? ""; info["line"] = h.panel.line
        if let asks = h.asks, let d = try? JSONEncoder().encode(asks) { info["asks"] = d }
        if let p = await picture(h.panel.pic), let at = try? UNNotificationAttachment(identifier: "pic", url: p, options: small ? nil : [UNNotificationAttachmentOptionsThumbnailHiddenKey: true]) { c.attachments.append(at) }
    }

    /// The icon for its kind, from the app itself. iOS moves the file it is given, so it gets a fresh one.
    private func icon(_ look: String) -> URL? {
        guard let d = UIImage(named: "kind-\(look)")?.pngData() else { return nil }
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).png")
        return (try? d.write(to: u)) == nil ? nil : u
    }

    /// A class, item or talent picture comes from the laptop once and stays on the phone (no game art in this public repo).
    private func picture(_ path: String?) async -> URL? {
        guard let path, path.range(of: "^/(book/icons|api/item)/[A-Za-z0-9_-]{1,80}[.]jpg$", options: .regularExpression) != nil, let b = OmaHomeStore.base, let k = OmaHomeStore.key else { return nil }
        let name = path.dropFirst().replacingOccurrences(of: "/", with: "-"), fm = FileManager.default
        let kept = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent(name)
        if !fm.fileExists(atPath: kept.path) {
            guard let u = URL(string: b + path) else { return nil }
            var r = URLRequest(url: u, timeoutInterval: 3); r.setValue("omashu=\(k)", forHTTPHeaderField: "Cookie")
            guard let (d, resp) = try? await net.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200, UIImage(data: d) != nil else { return nil }
            try? d.write(to: kept)
        }
        let copy = fm.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).jpg")
        return (try? fm.copyItem(at: kept, to: copy)) == nil ? nil : copy
    }

    // MARK: what he does with it

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) { done([]) }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler done: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        let name = info["name"] as? String ?? "", path = info["path"] as? String ?? ""
        let asks = (info["asks"] as? Data).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: [String: Any]] } ?? [:]
        var ask: [String: Any]?, what = ""
        let card = response.notification.request.identifier == OmaCard.id
        switch response.actionIdentifier {
        case UNNotificationDismissActionIdentifier: if card { Task { @MainActor in OmaCard.shared.swiped() } }
        case "talk", "gold", "tal", UNNotificationDefaultActionIdentifier: if let u = URL(string: path) { OmaAppPlugin.open(u, talk: response.actionIdentifier == "talk") }   // a tap opens the chat to read; Talk opens it listening
        case "reply":
            let text = ((response as? UNTextInputNotificationResponse)?.userText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty, var a = asks["reply"] { a["text"] = text; ask = a; what = text }
        case let id: if let a = asks[id] { ask = a; what = a["text"] as? String ?? (id == "invite" ? "The invite" : id.capitalized) }
        }
        guard let ask else { done(); return }
        Task { @MainActor in
            let code = await OmaHomeStore.post("/api/send", json: ask)
            OmaHomeLog.add("lock-screen \(response.actionIdentifier) -> \(code)")   // never what was said
            if card { await OmaCard.shared.put("pressed") }   // iOS takes an alert away once a button on it is pressed
            if code != 200 {
                let c = UNMutableNotificationContent()
                c.title = name.isEmpty ? "Didn’t send" : "Didn’t send to \(name)"; c.body = what; c.userInfo = ["path": path]
                try? await self.center.add(UNNotificationRequest(identifier: "oma-failed", content: c, trigger: nil))
            }
            done()
        }
    }
}

// Silence, mixed under whatever plays. Main thread only.
final class OmaAwake {
    static let shared = OmaAwake()
    private var player: AVAudioPlayer?
    private var wanted = false
    private(set) var why: String?
    var on: Bool { player?.isPlaying == true }

    private init() {
        let c = NotificationCenter.default
        c.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in   // a call ended: go on
            guard let t = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt, t == AVAudioSession.InterruptionType.ended.rawValue, let self, self.wanted else { return }
            self.play()
        }
        c.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.player = nil; if self.wanted { self.play() }
        }
    }

    func play() {
        wanted = true
        if on || OmaMic.awake { return }
        do {
            let s = AVAudioSession.sharedInstance()
            try s.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try s.setActive(true)
            if player == nil { player = try AVAudioPlayer(data: OmaAwake.silence); player?.numberOfLoops = -1 }
            why = player?.play() == true ? nil : "iOS wouldn't play"
        } catch { why = error.localizedDescription; player = nil }
    }
    /// Only the player stops. The sound session is left alone: the mic may be opening it at this very moment.
    func stop() { wanted = false; player?.stop() }

    /// One second of nothing, as a WAV: 8 kHz, 16 bit, one channel.
    private static let silence: Data = {
        let rate: UInt32 = 8000, bytes = rate * 2
        var d = Data()
        func le<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(Data("RIFF".utf8)); le(36 + bytes); d.append(Data("WAVEfmt ".utf8)); le(UInt32(16)); le(UInt16(1)); le(UInt16(1)); le(rate); le(bytes); le(UInt16(2)); le(UInt16(16))
        d.append(Data("data".utf8)); le(bytes); d.append(Data(count: Int(bytes)))
        return d
    }()
}
