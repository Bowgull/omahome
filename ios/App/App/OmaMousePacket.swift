import CryptoKit
import Foundation

/// The trackpad's fast-lane packet, byte for byte the same as Aang's `Laptop.movePacket` (omashuremote.ts):
/// 36 bytes = "OMV1" | session u32 LE | number u32 LE | x f64 LE | y f64 LE | first 8 bytes of HMAC-SHA256 over the
/// first 28 bytes, keyed with the laptop key's UTF-8 bytes. x, y are the total movement since the pad opened.
/// Foundation + CryptoKit only, so tools/omv1check can build it on a Mac and compare it with tools/omv1_vector.py.
enum OmaMousePacket {
    static func make(key: String, s: UInt32, n: UInt32, x: Double, y: Double) -> Data {
        var d = Data("OMV1".utf8)
        withUnsafeBytes(of: s.littleEndian) { d.append(contentsOf: $0) }
        withUnsafeBytes(of: n.littleEndian) { d.append(contentsOf: $0) }
        withUnsafeBytes(of: x.bitPattern.littleEndian) { d.append(contentsOf: $0) }
        withUnsafeBytes(of: y.bitPattern.littleEndian) { d.append(contentsOf: $0) }
        let mac = HMAC<SHA256>.authenticationCode(for: d, using: SymmetricKey(data: Data(key.utf8)))
        d.append(contentsOf: Array(mac).prefix(8))
        return d
    }
}
