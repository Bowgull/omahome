import ActivityKit
import Foundation

// Starts the lock-screen card once (if it isn't already up). Apple only lets an app start one while it's open.
enum OmaHomeLive {
    static func ensure() {
        guard #available(iOS 17.0, *), ActivityAuthorizationInfo().areActivitiesEnabled else { OmaHomeLog.add("live activities are off"); return }
        if !Activity<OmaHomeAttributes>.activities.isEmpty { return }
        do {
            _ = try Activity.request(attributes: OmaHomeAttributes(), content: .init(state: .init(), staleDate: nil), pushType: nil)
            OmaHomeLog.add("lock-screen card started")
        } catch { OmaHomeLog.add("lock-screen card failed: \(error.localizedDescription)") }
    }
}
