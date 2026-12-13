import Foundation

// The rules of hold-to-talk, without the microphone or Apple's recognizer (2026-12-13), so they can be tested on their
// own (ios/App/tools/takecheck). Every press is a numbered take:
//   capturing -> tail (a little more audio after the finger lifts) -> finishing -> done, exactly one result each.
// The audio always goes into the take's own list first and the recognizer reads it from there, so letting go before the
// recognizer is ready loses nothing, and a second take can record while the first one still finishes.

/// One take's audio, in order. Filled from the mic thread, read by one reader; safe from any thread.
final class OmaTakeAudio<Buffer> {
    private let lock = NSLock()
    private var waiting: [Buffer] = []
    private var ended = false
    private var reader: ((Buffer) -> Void)?
    private var onEnd: (() -> Void)?

    init(early: [Buffer]) { waiting = early }

    func add(_ b: Buffer) {
        lock.lock(); defer { lock.unlock() }
        if ended { return }
        if let reader { reader(b) } else { waiting.append(b) }     // handed over under the lock: never out of order
    }

    /// No more audio. The reader hears about it after the last buffer, also when it starts reading later.
    func end() {
        lock.lock(); defer { lock.unlock() }
        if ended { return }
        ended = true
        if reader != nil { onEnd?(); reader = nil; onEnd = nil }
    }

    /// Everything so far, then the rest as it comes. Both closures run under the lock: keep them short.
    func read(_ r: @escaping (Buffer) -> Void, end e: @escaping () -> Void) {
        lock.lock(); defer { lock.unlock() }
        for b in waiting { r(b) }
        waiting = []
        if ended { e() } else { reader = r; onEnd = e }
    }
}

/// Which takes exist and who may have a recognizer. Not thread-safe: the plugin uses it on the main thread only.
final class OmaTakeBook {
    enum Phase { case capturing, tail, finishing }
    struct Take { let id: Double; var phase: Phase; var hasSlot: Bool; var text: String }

    private(set) var takes: [Take] = []
    let slots: Int
    init(slots: Int) { self.slots = slots }

    var capturing: Double? { takes.first { $0.phase == .capturing }?.id }
    /// The mic has to stay on while anyone still records.
    var micNeeded: Bool { takes.contains { $0.phase != .finishing } }
    var busy: Bool { !takes.isEmpty }
    private var used = 0                                   // slots are given back when the recognizer is really closed, not when the take is done

    func has(_ id: Double) -> Bool { takes.contains { $0.id == id } }
    func text(_ id: Double) -> String { takes.first { $0.id == id }?.text ?? "" }

    /// A new press. Only one finger talks at a time; the number must be new.
    func begin(_ id: Double) -> Bool {
        if capturing != nil || has(id) { return false }
        takes.append(Take(id: id, phase: .capturing, hasSlot: false, text: ""))
        return true
    }
    /// The oldest take still without a recognizer, when there is room for one.
    func nextForSlot() -> Double? {
        guard used < slots, let i = takes.firstIndex(where: { !$0.hasSlot }) else { return nil }
        takes[i].hasSlot = true; used += 1
        return takes[i].id
    }
    func slotFreed() { used = max(0, used - 1) }

    func set(_ id: Double, _ p: Phase) { if let i = takes.firstIndex(where: { $0.id == id }) { takes[i].phase = p } }
    /// New words; true when they changed something.
    func heard(_ id: Double, _ s: String) -> Bool {
        guard let i = takes.firstIndex(where: { $0.id == id }), takes[i].text != s else { return false }
        takes[i].text = s
        return true
    }
    /// The take is over. Its last text, or nil when it was already over: one result each.
    func finish(_ id: Double) -> String? {
        guard let i = takes.firstIndex(where: { $0.id == id }) else { return nil }
        return takes.remove(at: i).text
    }
}
