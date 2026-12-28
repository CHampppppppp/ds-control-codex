import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil

/// Design 12.3: records one controller input while all desktop output is paused, then names it as a trigger.
/// It ends once everything has been let go for `quiet` seconds; nothing is judged before that.
/// Pure: the caller supplies what is held and the time.
package struct InputRecorder {
    package enum Outcome: Equatable { case trigger(String), failure(String), cancelled }
    package static let quiet = 1.0, limit = 15.0

    private struct Press { let name: String; let start: Double; var end: Double? }
    private var presses: [Press] = []
    private var held: Set<String> = []
    private var lastChange: Double
    private let started: Double
    /// Resume desktop output afterwards: it was running when recording began.
    package let resume: Bool
    /// Design 13: what the user chose to record; nil guesses from timing.
    package let kind: Bindings.Gesture?
    /// Design 15: the runtime's decision window, so what records also fires.
    package let window: Double
    package private(set) var outcome: Outcome?

    package init(at now: Double, resume: Bool, kind: Bindings.Gesture? = nil, window: Double = 0.15) {
        started = now; lastChange = now; self.resume = resume; self.kind = kind; self.window = window
    }

    /// `down`: button names, `l2`/`r2` past half (and `l2Full`/`r2Full` pulled to the end), stick directions past half
    /// (and `lsDown`… pushed to the edge), and `touchpadQ1`–`Q4` while touched.
    package mutating func receive(_ down: Set<String>, at now: Double) {
        guard outcome == nil else { return }
        for name in down.subtracting(held).sorted() { presses.append(Press(name: name, start: now)) }
        for name in held.subtracting(down) { if let i = presses.lastIndex(where: { $0.name == name && $0.end == nil }) { presses[i].end = now } }
        if down != held { held = down; lastChange = now }
        if held.isEmpty, !presses.isEmpty, now - lastChange + 1e-9 >= Self.quiet { outcome = Self.classify(presses.map { ($0.name, $0.start, $0.end ?? now) }, as: kind, window: window) }
        else if now - started >= Self.limit { outcome = .failure(presses.isEmpty ? L10n.t("app.inputRecorder.nothing.error") : L10n.t("app.inputRecorder.tooLong.error")) }
    }
    package mutating func cancel() { outcome = .cancelled }

    /// The snapshot as recorder names: the same names triggers use.
    package static func names(_ input: DesktopInput.Snapshot, press: Float = 0.5, full: Float = 0.92, edge: Float = 0.85) -> Set<String> {
        var down = Set(input.buttons.compactMap { TriggerStage.names[$0] })
        if input.l2 > press { down.insert("l2") }
        if input.r2 > press { down.insert("r2") }
        if input.l2 >= full { down.insert("l2Full") }
        if input.r2 >= full { down.insert("r2Full") }
        if input.actualR3 == true { down.insert("r3") }
        for (stick, x, y) in [("leftStick", input.leftX, input.leftY), ("rightStick", input.rightX, input.rightY)] where max(abs(x), abs(y)) > 0.5 {
            down.insert(stick + (abs(x) > abs(y) ? (x > 0 ? "Right" : "Left") : (y > 0 ? "Up" : "Down")))
        }
        if let name = GestureStage.edge("ls", input.leftX, input.leftY, at: edge) { down.insert(name) }
        if let name = GestureStage.edge("rs", input.rightX, input.rightY, at: edge) { down.insert(name) }
        return down
    }

    /// CFG-INPUT (design 4.1) 按住一组: each input pressed once, all held together; the time they were all held, down
    /// to a tenth of a second (0.3–3), becomes the gesture's time, which the card can change afterwards.
    package static func group(_ presses: [(name: String, start: Double, end: Double)]) -> Outcome {
        let names = Set(presses.map(\.name))
        guard presses.count == names.count, (1...4).contains(names.count) else { return .failure(L10n.t("app.inputRecorder.holdGroup.count.error")) }
        if let shallow = names.intersection(["l2", "r2"]).first { return .failure(L10n.t("app.inputRecorder.holdGroup.full.error", ["trigger": shallow == "l2" ? "L2" : "R2"])) }
        if names.contains(where: { Bindings.touch[$0] != nil }) { return .failure(L10n.t("app.inputRecorder.holdGroup.touchpad.error")) }
        if names.contains(where: Bindings.sticks.contains) { return .failure(L10n.t("app.inputRecorder.holdGroup.stick.error")) }
        let together = presses.map(\.end).min()! - presses.map(\.start).max()!
        guard together + 1e-9 >= Bindings.Trigger.holdSeconds.lowerBound else { return .failure(L10n.t("app.inputRecorder.holdGroup.duration.error")) }
        let tenths = min(30, Int((together * 10 + 1e-6).rounded(.down)))
        guard let trigger = Bindings.Trigger(.hold, Array(names), seconds: Double(tenths) / 10) as Bindings.Trigger?,
              Bindings.Trigger(trigger.key) != nil else { return .failure(L10n.t("app.inputRecorder.notGesture.error")) }
        return .trigger(trigger.key)
    }

    /// One key: tap, long-press (0.4s) or double-press. Several: pressed together (within `window`) is a chord;
    /// keys held from before the others went down until after the last one did are a prefix, the rest its steps.
    package static func classify(_ presses: [(name: String, start: Double, end: Double)], as kind: Bindings.Gesture? = nil, window: Double = 0.15) -> Outcome {
        // CFG-INPUT: a trigger pulled to the end and a stick pushed to the edge count only in a hold of a group, and
        // there they stand for the pull and the push (the half-way names they passed on the way are dropped).
        let fulls = Set(presses.map(\.name)).intersection(Bindings.fulls + Bindings.edges)
        if kind == .hold, !fulls.isEmpty || presses.count > 1 && Set(presses.map(\.name)).count > 1
            || presses.contains(where: { !Bindings.buttons.contains($0.name) && Bindings.touch[$0.name] == nil }) {
            let passed = Set(fulls.compactMap { full in full.hasSuffix("Full") ? String(full.dropLast(4)) : Bindings.edgeOf.first { $0.value == full }?.key })
            return group(presses.filter { !passed.contains($0.name) })
        }
        let presses = presses.filter { !Bindings.fulls.contains($0.name) && !Bindings.edges.contains($0.name) }
        let names = Set(presses.map(\.name))
        let text: String
        if let kind {
            let one = names.count == 1 ? presses.first!.name : nil
            switch kind {
            case .hold: guard let one else { return .failure(L10n.t("app.inputRecorder.hold.error")) }; text = "hold:" + one
            case .double: guard let one, presses.count >= 2 else { return .failure(L10n.t("app.inputRecorder.double.error")) }; text = "double:" + one
            case .tap: guard let one, one.hasPrefix("touchpad") else { return .failure(L10n.t("app.inputRecorder.tap.error")) }; text = "tap:" + one
            case .chord: guard names.count >= 2, presses.count == names.count else { return .failure(L10n.t("app.inputRecorder.chord.count.error")) }
                // The same window the runtime uses, so what records also fires; one held before the other is 搓招.
                guard presses.map(\.start).max()! - presses.map(\.start).min()! <= window else {
                    return .failure(L10n.t("app.inputRecorder.chord.together.error"))
                }
                text = "chord:" + presses.map(\.name).joined(separator: "+")
            case .seq: guard case .trigger(let key) = classify(presses, window: window), key.hasPrefix("seq:") else { return .failure(L10n.t("app.inputRecorder.seq.error")) }
                text = key
            }
        } else if names.count == 1, let first = presses.first {
            if presses.count >= 2 { text = "double:" + first.name }
            else { text = (first.end - first.start >= TriggerStage.holdTime ? "hold:" : "tap:") + first.name }
        } else if presses.count == names.count, presses.map(\.start).max()! - presses.map(\.start).min()! <= window {
            text = "chord:" + presses.map(\.name).joined(separator: "+")
        } else {
            // The first one or two keys, still held when the last of the others went down; the longest that fits.
            let ordered = presses.sorted { $0.start < $1.start }
            guard let count = [2, 1].first(where: { k in
                let prefix = ordered.prefix(k), steps = ordered.dropFirst(k)
                return !steps.isEmpty && Set(prefix.map(\.name)).count == k && steps.allSatisfy { step in !prefix.contains { $0.name == step.name } }
                    && prefix.allSatisfy { $0.end >= steps.last!.start }
            }) else { return .failure(L10n.t("app.inputRecorder.unrecognized.error")) }
            text = "seq:" + ordered.prefix(count).map(\.name).joined(separator: "+") + ">" + ordered.dropFirst(count).map(\.name).joined(separator: ",")
        }
        guard let trigger = Bindings.Trigger(text) else { return .failure(L10n.t("app.inputRecorder.notCombo.error")) }
        return .trigger(trigger.key)
    }
}
