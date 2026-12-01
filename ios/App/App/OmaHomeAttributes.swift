import ActivityKit
import Foundation

// The lock-screen card (approved 2026-12-01): two keys, no text. Nothing on it changes, so the state is a stub.
struct OmaHomeAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable { var on: Bool = true }
}
