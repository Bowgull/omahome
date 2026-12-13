import Foundation
// Checks OmaTake.swift on any Mac, without a microphone:
//   swiftc App/OmaTake.swift tools/takecheck/main.swift -o takecheck && ./takecheck
func check(_ ok: Bool, _ what: String) { if !ok { print("FAILED: \(what)"); exit(1) } }

// audio: in order, whole, whoever reads it and whenever
for round in 0..<300 {
    let a = OmaTakeAudio<Int>(early: [0, 1, 2]), done = DispatchSemaphore(value: 0)
    var got: [Int] = []
    DispatchQueue.global().async { for i in 3..<200 { a.add(i) }; a.end(); a.add(999) }
    DispatchQueue.global().async { if round % 3 == 0 { usleep(200) }; a.read({ got.append($0) }, end: { done.signal() }) }
    check(done.wait(timeout: .now() + 2) == .success, "the reader hears the end")
    check(got == Array(0..<200), "audio in order, nothing lost, nothing after the end")
}

// takes: two quick presses
let b = OmaTakeBook(slots: 2)
check(b.begin(1), "first"); check(!b.begin(2), "one finger at a time"); check(!b.begin(1), "a number is used once")
check(b.nextForSlot() == 1, "slot 1"); b.set(1, .tail); check(b.micNeeded, "the tail still records")
check(b.begin(2), "the next press is welcome in the tail"); b.set(1, .finishing); check(b.nextForSlot() == 2, "slot 2")
b.set(2, .finishing); check(b.begin(3), "third"); check(b.nextForSlot() == nil, "never more than two recognizers")
check(b.heard(1, "hi") && !b.heard(1, "hi"), "only news is news"); check(b.finish(1) == "hi" && b.finish(1) == nil, "one result each")
check(b.nextForSlot() == nil, "a slot is free only when the recognizer is really closed"); b.slotFreed(); check(b.nextForSlot() == 3, "then the third gets it")

// thousands of random presses: one result each, at most two recognizers, all slots come back
var rng = SystemRandomNumberGenerator(), open: Set<Double> = [], results: [Double: Int] = [:], begun: Set<Double> = [], next = 10.0
let r = OmaTakeBook(slots: 2)
for _ in 0..<50_000 {
    switch Int.random(in: 0..<6, using: &rng) {
    case 0: if r.begin(next) { begun.insert(next) }; next += 1
    case 1: if let c = r.capturing { r.set(c, .tail) }
    case 2: if let t = r.takes.first(where: { $0.phase == .tail }) { r.set(t.id, .finishing) }
    case 3: if let t = r.takes.randomElement(using: &rng), t.phase == .finishing, r.finish(t.id) != nil { results[t.id, default: 0] += 1 }
    case 4: if let s = r.nextForSlot() { open.insert(s) }
    default: if let o = open.randomElement(using: &rng), !r.has(o) { open.remove(o); r.slotFreed() }
    }
    check(open.count <= 2, "at most two recognizers")
}
for t in r.takes { if r.finish(t.id) != nil { results[t.id, default: 0] += 1 } }
check(results.count == begun.count && results.values.allSatisfy { $0 == 1 }, "exactly one result for every press")
print("takes ok: \(begun.count) presses")
