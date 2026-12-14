import ActivityKit
import Capacitor
import Foundation
import UIKit

// The app itself (CONTRACT.md "OmaApp"): version and when the sideload runs out, the lock-screen card on and off,
// and the `open` / `resume` events. Deep links can arrive before the page is loaded (a cold start from the lock card
// or an alert); they wait in `pending` until the plugin exists, then Capacitor keeps them until the page listens.
@objc(OmaAppPlugin)
public class OmaAppPlugin: CAPPlugin, CAPBridgedPlugin {
    public let identifier = "OmaAppPlugin"
    public let jsName = "OmaApp"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "info", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "live", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "alerts", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "alertsOn", returnType: CAPPluginReturnPromise),
    ]

    private static weak var shared: OmaAppPlugin?
    private static var pending: [String] = []

    /// omahome://talk -> "talk", omahome://chat/whisper/Name -> "chat/whisper/Name". Nil for anything else.
    static func path(of url: URL) -> String? {
        guard url.scheme?.lowercased() == "omahome", let host = url.host, !host.isEmpty else { return nil }
        let rest = url.path.split(separator: "/").map { String($0).removingPercentEncoding ?? String($0) }
        let path = ([host] + rest).joined(separator: "/")
        guard path == "talk" || path == "updates" || path.hasPrefix("chat/") else { return nil }   // updates: an update alert's tap
        return path
    }

    /// From SceneDelegate (main thread), cold start or warm.
    static func open(_ url: URL) {
        guard let p = path(of: url) else { return }
        OmaHomeLog.add("open \(p)")
        if let s = shared { s.notifyListeners("open", data: ["path": p], retainUntilConsumed: true) } else { pending.append(p) }
    }

    override public func load() {
        OmaAppPlugin.shared = self
        for p in OmaAppPlugin.pending { notifyListeners("open", data: ["path": p], retainUntilConsumed: true) }
        OmaAppPlugin.pending = []
        NotificationCenter.default.addObserver(self, selector: #selector(foreground), name: UIApplication.willEnterForegroundNotification, object: nil)
    }

    @objc private func foreground() { notifyListeners("resume", data: [:]) }

    @objc func info(_ call: CAPPluginCall) {
        let b = Bundle.main.infoDictionary ?? [:]
        call.resolve(["version": b["CFBundleShortVersionString"] as? String ?? "",
                      "build": b["CFBundleVersion"] as? String ?? "",
                      "expires": OmaAppPlugin.expires().map { ISO8601DateFormatter().string(from: $0) } ?? NSNull()])
    }

    /// The sideload's end date: ExpirationDate in embedded.mobileprovision, a plist inside a signed (CMS) blob.
    static func expires() -> Date? {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let blob = try? Data(contentsOf: url),
              let start = blob.range(of: Data("<?xml".utf8)),
              let end = blob.range(of: Data("</plist>".utf8), in: start.lowerBound..<blob.endIndex),
              let plist = try? PropertyListSerialization.propertyList(from: blob[start.lowerBound..<end.upperBound], format: nil) as? [String: Any]
        else { return nil }
        return plist["ExpirationDate"] as? Date
    }

    /// Does iOS let this app show alerts: on, off, ask (he never answered).
    @objc func alerts(_ call: CAPPluginCall) { Task { call.resolve(["state": await OmaAlerts.shared.state()]) } }
    @objc func alertsOn(_ call: CAPPluginCall) { Task { call.resolve(["state": await OmaAlerts.shared.turnOn()]) } }

    @objc func live(_ call: CAPPluginCall) {
        let on = call.getBool("on") ?? false
        Task { @MainActor in
            if on { call.resolve(OmaAppPlugin.startCard()) } else { await OmaAppPlugin.endCard(); call.resolve(["on": false]) }
        }
    }

    /// Starts the lock-screen card if it isn't up. Apple only lets an app start one while it is open.
    @MainActor static func startCard() -> [String: Any] {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { OmaHomeLog.add("live activities are off"); return ["on": false, "why": "Live Activities are off for OmaHome"] }
        if !Activity<OmaHomeAttributes>.activities.isEmpty { return ["on": true] }
        do {
            _ = try Activity.request(attributes: OmaHomeAttributes(), content: .init(state: .init(), staleDate: nil), pushType: nil)
            OmaHomeLog.add("lock-screen card started")
            return ["on": true]
        } catch {
            OmaHomeLog.add("lock-screen card failed: \(error.localizedDescription)")
            return ["on": false, "why": error.localizedDescription]
        }
    }

    @MainActor static func endCard() async {
        for a in Activity<OmaHomeAttributes>.activities { await a.end(nil, dismissalPolicy: .immediate) }
        OmaHomeLog.add("lock-screen card ended")
    }
}
