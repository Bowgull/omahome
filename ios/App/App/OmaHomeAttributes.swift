import ActivityKit
import Foundation

// The quiet lock-screen card (sheet 132, 2026-12-16): his level and place while WoW runs. The laptop writes both lines.
struct OmaHomeAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable { var title: String; var body: String }
}
