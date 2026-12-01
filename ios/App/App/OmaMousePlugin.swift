import Capacitor
import Foundation
import Network

// The trackpad's fast lane (CONTRACT.md "OmaMouse"): one UDP packet per move straight to the laptop, no Aang in
// between. Fire and forget. The laptop's address, port and key come from the page (Aang's /api/omahome/config) and
// stay in this phone's Keychain. The page falls back to /api/mv when status().ok is false.
@objc(OmaMousePlugin)
public class OmaMousePlugin: CAPPlugin, CAPBridgedPlugin {
    public let identifier = "OmaMousePlugin"
    public let jsName = "OmaMouse"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "configure", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "move", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "status", returnType: CAPPluginReturnPromise),
    ]

    private let queue = DispatchQueue(label: "omahome.mouse")
    // everything below is touched on `queue` only
    private var host = "", port: UInt16 = 0, key = ""
    private var conn: NWConnection?
    private var state: NWConnection.State = .setup
    private var sent = 0

    override public func load() {
        queue.async {
            self.host = OmaHomeStore.read("mouse.host") ?? ""
            self.port = UInt16(OmaHomeStore.read("mouse.port") ?? "") ?? 0
            self.key = OmaHomeStore.read("mouse.key") ?? ""
            self.connect()
        }
    }

    @objc func configure(_ call: CAPPluginCall) {
        guard let h = call.getString("host"), !h.isEmpty, let p = call.getInt("port"), p > 0, p < 65536,
              let k = call.getString("key"), !k.isEmpty else { call.reject("host, port and key are needed"); return }
        queue.async {
            if h != self.host || UInt16(p) != self.port || k != self.key {
                OmaHomeStore.set(h, for: "mouse.host"); OmaHomeStore.set(String(p), for: "mouse.port"); OmaHomeStore.set(k, for: "mouse.key")
                self.host = h; self.port = UInt16(p); self.key = k
                self.conn?.cancel(); self.conn = nil
            }
            self.connect()
            call.resolve()
        }
    }

    @objc func move(_ call: CAPPluginCall) {
        let s = UInt32(truncatingIfNeeded: Int64(call.getDouble("s") ?? 0))
        let n = UInt32(truncatingIfNeeded: Int64(call.getDouble("n") ?? 0))
        let x = call.getDouble("x") ?? 0, y = call.getDouble("y") ?? 0
        call.resolve()                                       // fire and forget: the page never waits on a move
        queue.async {
            guard !self.key.isEmpty else { return }
            self.connect()
            guard let c = self.conn else { return }
            c.send(content: OmaMousePacket.make(key: self.key, s: s, n: n, x: x, y: y), completion: .idempotent)
            self.sent += 1
        }
    }

    @objc func status(_ call: CAPPluginCall) {
        queue.async {
            var ok = !self.host.isEmpty && self.port > 0 && !self.key.isEmpty && self.conn != nil
            if case .failed = self.state { ok = false }
            if case .cancelled = self.state { ok = false }
            if case .waiting = self.state { ok = false }
            call.resolve(["ok": ok, "sent": self.sent])
        }
    }

    /// One UDP "connection" (just a remembered destination); made again if it failed or the settings changed.
    private func connect() {
        guard !host.isEmpty, port > 0, let p = NWEndpoint.Port(rawValue: port) else { return }
        if let c = conn {
            switch c.state { case .failed, .cancelled: conn = nil; default: return }
        }
        let c = NWConnection(host: NWEndpoint.Host(host), port: p, using: .udp)
        c.stateUpdateHandler = { [weak self, weak c] st in
            guard let self, let c, self.conn === c else { return }
            self.state = st
            if case .failed(let e) = st { OmaHomeLog.add("mouse lane failed: \(e)"); c.cancel() }
        }
        state = .setup
        conn = c
        c.start(queue: queue)
    }
}
