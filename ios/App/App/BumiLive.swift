import ActivityKit
import Foundation

// Starts the lock-screen card once (if it isn't already up). Apple only lets an app start one while it's open.
enum BumiLive {
    static func ensure() {
        guard #available(iOS 17.0, *), ActivityAuthorizationInfo().areActivitiesEnabled else { BumiLog.add("live activities are off"); return }
        if !Activity<BumiAttributes>.activities.isEmpty { return }
        do {
            _ = try Activity.request(attributes: BumiAttributes(), content: .init(state: .init(), staleDate: nil), pushType: nil)
            BumiLog.add("lock-screen card started")
        } catch { BumiLog.add("lock-screen card failed: \(error.localizedDescription)") }
    }
}
