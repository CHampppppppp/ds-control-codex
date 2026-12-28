/// L2 held and the right stick: AIDA's window goes where the stick is pushed, as the floating keyboard does.
/// The stick is AIDA's from the push until it is back at rest, so nothing scrolls behind it; a
/// stick already pushed when L2 comes down goes on with what it was doing.
package struct AidaDrag {
    package enum Event: Equatable { case move(x: Double, y: Double, dt: Double), end }
    private var last: Double?, busy = false, hidden = false
    package init() {}

    package mutating func receive(_ input: inout DesktopInput.Snapshot, open: Bool, at now: Double) -> Event? {
        let x = Double(input.rightX), y = Double(input.rightY), resting = Float((x * x + y * y).squareRoot()) <= PadKeyboard.dragDeadzone
        if resting { busy = false; hidden = false }
        var event: Event?
        if open, !resting, !busy, input.l2 >= (last == nil ? PadKeyboard.triggerDown : PadKeyboard.triggerRest) {
            event = .move(x: x, y: y, dt: last.map { min(max(now - $0, 0), PadKeyboard.dragStep) } ?? 0)
            last = now; hidden = true
        } else {
            if last != nil { last = nil; event = .end }
            busy = !resting
        }
        if hidden { input.rightX = 0; input.rightY = 0 }
        return event
    }
}
