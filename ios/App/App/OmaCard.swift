import ActivityKit
import Foundation
import UIKit

// Puts the quiet card up, keeps it right and takes it down. Apple only lets an app start one while it is open, so it
// starts then; after that the app can change it from the background. He swiped it away: it stays away until he opens
// the app again.
@MainActor final class OmaCard {
    static let shared = OmaCard()
    struct Says: Decodable { let title: String; let body: String; let rev: String }

    private(set) var rev = ""
    private var tried = false
    private var freshAt = Date.distantPast
    private let staleAfter: TimeInterval = 15 * 60

    /// The app came to the front.
    func front() { tried = false }

    /// After every answer from the laptop; nil = WoW is closed.
    func show(_ s: Says?) async {
        guard let s else { await end(); return }
        let now = Date(), content = ActivityContent(state: OmaHomeAttributes.ContentState(title: s.title, body: s.body), staleDate: now.addingTimeInterval(staleAfter))
        let up = Activity<OmaHomeAttributes>.activities.filter { $0.activityState == .active || $0.activityState == .stale }
        if let one = up.first {
            for extra in up.dropFirst() { await extra.end(nil, dismissalPolicy: .immediate) }
            if s.rev != rev || now.timeIntervalSince(freshAt) > staleAfter / 3 { await one.update(content); freshAt = now }
        } else if !tried, UIApplication.shared.applicationState == .active {
            tried = true
            if !ActivityAuthorizationInfo().areActivitiesEnabled { OmaHomeLog.add("live activities are off") }
            else {
                do { _ = try Activity.request(attributes: OmaHomeAttributes(), content: content, pushType: nil); freshAt = now; OmaHomeLog.add("lock-screen card started") }
                catch { OmaHomeLog.add("lock-screen card failed: \(error.localizedDescription)") }
            }
        }
        rev = s.rev
    }

    func end() async {
        rev = ""
        let all = Activity<OmaHomeAttributes>.activities
        if all.isEmpty { return }
        for a in all { await a.end(nil, dismissalPolicy: .immediate) }
        OmaHomeLog.add("lock-screen card ended")
    }
}
