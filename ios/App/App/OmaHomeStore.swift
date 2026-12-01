import Foundation
import Security

// Where Aang lives and the phone's pairing key. Both come from the pairing link on first run and stay in this
// phone's Keychain: the repo is public, so no address or key is ever in the code.
enum OmaHomeStore {
    private static let service = "com.bowgull.omahome"

    static func set(_ value: String, for account: String) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock   // the lock-screen Reload works while locked
        SecItemAdd(add as CFDictionary, nil)
    }

    static func read(_ account: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account,
                                kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static var base: String? { read("base") }
    static var key: String? { read("key") }

    /// "http://host:port/pair/KEY" -> (base, key). Nil if it isn't a pairing link.
    static func parse(pairLink: String) -> (base: String, key: String)? {
        guard let u = URL(string: pairLink.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = u.scheme, let host = u.host else { return nil }
        let parts = u.path.split(separator: "/")
        guard parts.count == 2, parts[0] == "pair", parts[1].count >= 20 else { return nil }
        let port = u.port.map { ":\($0)" } ?? ""
        return ("\(scheme)://\(host)\(port)", String(parts[1]))
    }

    /// One call to Aang the way the remote page makes it (the pairing cookie + the x-omashu header).
    static func post(_ path: String, json: [String: Any]) async -> Int {
        guard let b = base, let k = key, let url = URL(string: b + path) else { return -1 }
        var r = URLRequest(url: url, timeoutInterval: 6)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("1", forHTTPHeaderField: "x-omashu")
        r.setValue("omashu=\(k)", forHTTPHeaderField: "Cookie")
        r.httpBody = try? JSONSerialization.data(withJSONObject: json)
        do { let (_, resp) = try await URLSession.shared.data(for: r); return (resp as? HTTPURLResponse)?.statusCode ?? -1 } catch { return -1 }
    }
}
