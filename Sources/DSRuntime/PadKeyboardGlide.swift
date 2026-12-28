import DSProtocol
import Foundation

/// KBD-GLIDE: a finger on the touchpad moves the floating keyboard's focus the way a laptop's trackpad moves a pointer:
/// by how far it slides, from the cap that has the focus, wherever on the pad it lands. What keeps it steady is the
/// finger's speed, not a low sensitivity: slower than a deliberate slide it does not count at all, and a quick one goes
/// further. Pure: the page (`slide` in ui/src/keyboard/overlay.tsx) turns the
/// distances into caps and holds on to the focused one until the slide is clearly past its edge.
package struct PadKeyboardGlide {
    package init() {}
    /// A slide in keys (1 is one letter cap across, one row down); `fresh`: from the middle of the focused cap.
    package struct Slide: Equatable {
        package var x: Double, y: Double, fresh: Bool
        package init(x: Double, y: Double, fresh: Bool = false) { self.x = x; self.y = y; self.fresh = fresh }
    }

    /// The pad's units a key takes at an ordinary speed (DualSense: 1920 × 1080, about 33 a millimetre).
    package static let keyWidth = 100.0, keyHeight = 160.0
    /// Speeds in units a second. Under `still` the finger only wavers: nothing counts. From `moving` a slide counts in
    /// full (between the two, in part, so there is no jolt); from `quick` up to `fastest` it goes up to `reach` times as far.
    package static let still = 160.0, moving = 400.0, quick = 800.0, fastest = 3000.0, reach = 1.8
    /// The speed is taken over about this long: single reports are too short, and over Bluetooth they come in clumps.
    private static let speedMemory = 0.03
    /// A finger that just landed, rested or pressed moves this far before it slides.
    package static let slop = 30.0
    /// Within `restRadius` for `restTime` seconds it is resting: what it slid towards the next cap is forgotten.
    package static let restRadius = 12.0, restTime = 0.2
    /// The slide's lesser direction, as a share of the greater (in keys): nothing of it counts under the first, all of
    /// it over the second, so a long slide along a row stays in the row.
    package static let straight = 0.35, slanted = 0.7
    /// How far back, in keys, the slide's direction is taken from (single reports are too short to have one).
    private static let headingMemory = 0.4

    private var finger: TouchpadInput.Contact?
    /// Where the finger waits to leave the slop; nil while it slides.
    private var start: (x: Double, y: Double)?
    private var rest = (x: 0.0, y: 0.0, since: 0.0)
    private var heading = (x: 0.0, y: 0.0)
    private var fresh = true
    private var speed = (x: 0.0, y: 0.0), seen = 0.0

    /// How much of a slide at `speed` counts.
    package static func gain(_ speed: Double) -> Double {
        if speed < moving { return max(0, (speed - still) / (moving - still)) }
        return 1 + (reach - 1) * min(max((speed - quick) / (fastest - quick), 0), 1)
    }

    /// The next report starts anew where the finger is (a press, the keyboard opening).
    package mutating func restart() { finger = nil }

    package mutating func receive(_ points: [TouchpadInput.Contact], at now: Double) -> Slide? {
        // The finger that is sliding goes on; another one on the pad beside it changes nothing.
        guard let last = finger, let point = points.first(where: { $0.id == last.id }) else {
            finger = points.first
            if let finger { wait(at: finger, now) }
            return nil
        }
        finger = point
        let dt = max(now - seen, 0.0001), keep = exp(-dt / Self.speedMemory)
        seen = now
        // As a vector, so a tremble to and fro cancels itself out.
        speed = (speed.x * keep + Double(point.x - last.x) * (1 - keep) / dt, speed.y * keep + Double(point.y - last.y) * (1 - keep) / dt)
        let x = Double(point.x), y = Double(point.y)
        if hypot(x - rest.x, y - rest.y) > Self.restRadius { rest = (x, y, now) }
        else if now - rest.since >= Self.restTime { start = (x, y); rest = (x, y, now); return nil }

        var dx = (x - Double(last.x)) / Self.keyWidth, dy = (y - Double(last.y)) / Self.keyHeight
        if let from = start {
            let length = hypot(x - from.x, y - from.y)
            guard length > Self.slop else { return nil }
            // What is past the slop counts, in the direction it left it.
            dx = (x - from.x) / Self.keyWidth; dy = (y - from.y) / Self.keyHeight
            heading = (dx, dy); start = nil; fresh = true
            dx *= 1 - Self.slop / length; dy *= 1 - Self.slop / length
        } else {
            let keep = exp(-hypot(dx, dy) / Self.headingMemory)
            heading = (heading.x * keep + dx, heading.y * keep + dy)
        }
        let across = abs(heading.x), along = abs(heading.y)
        let share = min(across, along) / max(across, along, .leastNonzeroMagnitude)
        let weight = min(max((share - Self.straight) / (Self.slanted - Self.straight), 0), 1)
        if across >= along { dy *= weight } else { dx *= weight }
        let gain = Self.gain(hypot(speed.x, speed.y))
        dx *= gain; dy *= gain
        guard dx != 0 || dy != 0 else { return nil }
        defer { fresh = false }
        return Slide(x: dx, y: dy, fresh: fresh)
    }

    private mutating func wait(at point: TouchpadInput.Contact, _ now: Double) {
        start = (Double(point.x), Double(point.y)); rest = (Double(point.x), Double(point.y), now)
        speed = (0, 0); seen = now
    }
}
