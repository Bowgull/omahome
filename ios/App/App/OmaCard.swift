import ActivityKit
import Foundation
import UIKit
import UserNotifications

// The quiet card: his level and place on the lock screen while WoW runs. Since 1.3 (sheet 140) it is a silent alert, so it
// can be held open like a whisper: wave, salute, bow, laugh, reload. No sound, no buzz, and it doesn't light the screen.
// It is one alert under one name: a new place replaces the old one. Unlocking slides it out of sight, so it is put back
// after every lock. He swiped it away: it stays away until he opens the app again.
@MainActor final class OmaCard {
    static let shared = OmaCard()
    nonisolated static let id = "oma-card"
    struct Says: Decodable { let title: String; let body: String; let rev: String; let held: OmaAlerts.Held? }

    private var says: Says?
    private var away = false
    private var cleaned = false
    /// Which card the laptop needn't send again, also while it is swiped away.
    var rev: String { says?.rev ?? "" }

    /// The app came to the front.
    func front() { away = false }
    func swiped() { away = true; OmaHomeLog.add("lock-screen card swiped away") }

    /// After every answer from the laptop; nil = WoW is closed.
    func show(_ s: Says?) async {
        await endOld()
        guard let s else { await end(); return }
        let new = s.rev != rev
        says = s
        if new { await put("new") }
    }

    /// Puts it up, or back on top. Not while the app is on screen.
    func put(_ why: String) async {
        guard let s = says, !away, UIApplication.shared.applicationState != .active else { return }
        let c = UNMutableNotificationContent()
        c.title = s.title; c.body = s.body
        c.interruptionLevel = .passive; c.relevanceScore = 0
        c.threadIdentifier = Self.id
        var info: [String: Any] = ["path": "omahome://open"]
        if let h = s.held { c.categoryIdentifier = "card"; await OmaAlerts.shared.dress(c, h, &info, small: false) }
        c.userInfo = info
        // fetching the picture takes a moment: WoW may have closed, the place changed or the app opened meanwhile
        guard s.rev == rev, !away, UIApplication.shared.applicationState != .active else { return }
        do { try await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: Self.id, content: c, trigger: nil)); OmaHomeLog.add("lock-screen card: \(why)") }
        catch { OmaHomeLog.add("lock-screen card failed: \(error.localizedDescription)") }
    }

    func end() async {
        guard says != nil else { return }
        says = nil
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.id])
        OmaHomeLog.add("lock-screen card ended")
    }

    /// App 1.2 showed it as a Live Activity, which Apple doesn't let him hold open. One of those may still be up after the update.
    private func endOld() async {
        guard !cleaned else { return }
        cleaned = true
        for a in Activity<OmaHomeAttributes>.activities { await a.end(nil, dismissalPolicy: .immediate) }
    }
}
