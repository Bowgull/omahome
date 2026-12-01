import Foundation
// Prints OmaMousePacket for the same inputs as tools/omv1_vector.py. Built and compared on the GitHub runner:
//   swiftc App/OmaMousePacket.swift tools/omv1check/main.swift -o omv1check && diff <(./omv1check) <(python3 tools/omv1_vector.py)
let vectors: [(String, UInt32, UInt32, Double, Double)] = [
    ("test-key-not-real", 7, 42, 12.5, -3.25),
    ("another test key", 4294967295, 0, 0.0, 1234.0625),
    ("k", 1, 1, -0.1, 1e-9),
]
for v in vectors {
    print(OmaMousePacket.make(key: v.0, s: v.1, n: v.2, x: v.3, y: v.4).map { String(format: "%02x", $0) }.joined())
}
