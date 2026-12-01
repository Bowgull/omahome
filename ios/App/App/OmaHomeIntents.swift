import AppIntents
import Foundation

// Reload WoW from the lock screen without opening OmaHome. LiveActivityIntent runs in the app's own process,
// so it can read the Keychain and call Aang the way the reload key on the home page does.
@available(iOS 17.0, *)
struct ReloadWowIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Reload WoW"
    static var description = IntentDescription("Reloads World of Warcraft's interface on Omashu.")
    init() {}
    func perform() async throws -> some IntentResult {
        let code = await OmaHomeStore.post("/api/send", json: ["act": "reload"])
        OmaHomeLog.add("lock-screen reload -> \(code)")
        return .result()
    }
}

// A tiny log the spike shows on screen, so every lock-screen tap can be checked afterwards.
enum OmaHomeLog {
    static func add(_ s: String) {
        let d = UserDefaults.standard
        var a = d.stringArray(forKey: "omahome.log") ?? []
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
        a.append("\(f.string(from: Date()))  \(s)")
        d.set(Array(a.suffix(40)), forKey: "omahome.log")
    }
    static var lines: [String] { UserDefaults.standard.stringArray(forKey: "omahome.log") ?? [] }
}
