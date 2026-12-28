// DesktopHosts.swift — what the input rules ask of the program around them: scrolling with its clicks and its end, the
// safety wall, and every action that is not a key. What only the system can do is `DeskParts`.
//
// REMIND-WHEEL (maintainer 2026-12-08): "scrolled to the top or the bottom, it can't go on: feel that it is at the end,
// instead of clicking on." The stick only sends wheel events into another program and hears nothing back, so the scroll bar
// under the pointer is asked instead. A bar at 0 or 1 that has not moved while the stick pushed on the same way is the end:
// the clicks stop and one `edge` plays. Pushing back the other way (or the bar moving) lets the clicks go on. A program that
// shows no scroll bar stays as before (clicking), since nothing can tell.
import DSAudio
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL

package struct DeskParts {
    /// Opens an app, a file or an address; false when there is nothing to open.
    package let open: (String) -> Bool
    package let media: (MediaKey) -> Void
    package let lockScreen: (KeyOutput) -> Void
    /// The next window of the application in front, on a system without a shortcut for it.
    package let switchWindow: Part<() -> Bool>
    /// Whether dictation would be heard; says why not. Only where a system device carries the controller's sound.
    package let dictationAllowed: Part<() -> Bool>
    /// Where the scroll bar under the point is, 0…1, and nil when nothing answers; on any thread.
    package let scrollBar: (_ point: CGPoint, _ vertical: Bool, _ answer: @escaping @Sendable (Double?) -> Void) -> Void
    package init(open: @escaping (String) -> Bool, media: @escaping (MediaKey) -> Void, lockScreen: @escaping (KeyOutput) -> Void,
                 switchWindow: Part<() -> Bool>, dictationAllowed: Part<() -> Bool>,
                 scrollBar: @escaping (CGPoint, Bool, @escaping @Sendable (Double?) -> Void) -> Void) {
        self.open = open; self.media = media; self.lockScreen = lockScreen; self.switchWindow = switchWindow
        self.dictationAllowed = dictationAllowed; self.scrollBar = scrollBar
    }
}

extension InputHost {
    package static func app(_ parts: DeskParts, output: PadOutput, desk: @escaping () -> DesktopControl) -> InputHost {
        InputHost(pointer: { desk().pointer }, execute: { desk().execute($0) }, feel: { output.haptics }, keyLog: KeyLog.shared,
                  cue: { HapticEvents.shared.emit($0) }, open: parts.open, media: parts.media, handoff: { Handoff.shared.press() },
                  lockScreen: parts.lockScreen, switchWindow: parts.switchWindow.value, canStartDictation: parts.dictationAllowed.value ?? { true },
                  confirmClaims: { PhysicalConfirm.shared.claim(&$0) },   // PICK-GUARD
                  touchClaimed: { Lab.shared.touchClaimed }, sticksClaimed: { Lab.shared.capturing },
                  handoffLetGo: { Handoff.shared.letGo() }, computers: { Handoff.shared.wheel }, hopTo: { Handoff.shared.go($0) })
    }
}

extension DesktopHost {
    /// `scroll`: sends the wheel; false when it was not sent. `location`: where the pointer is.
    package static func app(_ parts: DeskParts, output: PadOutput, scroll: @escaping (Int32, Int32) -> Bool, location: @escaping () -> CGPoint?) -> DesktopHost {
        let stick = StickScroll(send: scroll, location: location, bar: parts.scrollBar)
        return DesktopHost(scroll: { stick.scroll(dx: $0, dy: $1) }, wall: { output.wall($0, on: $1) }, home: { Handoff.shared.home() }, usage: UsageRecorder())
    }
}

extension PadOutput {
    /// The safety wall: the trigger use `safety-wall` (`--safe-trigger damped` for one launch).
    package func wall(_ side: DesktopInput.Side, on: Bool) {
        guard ready else { return }
        let side: TriggerSide = side == .left ? .left : .right, name = TriggerUse.effect("safety-wall")
        do { try haptics.setWall(named: name, side: side, on: on) }
        catch {
            // The safety stays, also when a damaged catalog has no such effect.
            let (mode, params) = (name == "damped-wall" ? TriggerEffect.damped : .wall).modeAndParams
            haptics.setWallBytes([mode] + params + Array(repeating: 0, count: 10 - params.count), side: side, on: on)
        }
    }
}

/// The stick's scrolling: it clicks like the Agent's ratchet, denser as it goes faster, until there is nothing more to scroll.
package final class StickScroll {
    package static let every = 0.08
    private let send: (Int32, Int32) -> Bool, location: () -> CGPoint?, bar: (CGPoint, Bool, @escaping @Sendable (Double?) -> Void) -> Void
    private var ratchet = ScrollRatchet(), end = ScrollEndState(), asking = false, askedAt = -Double.infinity, scrolledAt = -Double.infinity

    package init(send: @escaping (Int32, Int32) -> Bool, location: @escaping () -> CGPoint?, bar: @escaping (CGPoint, Bool, @escaping @Sendable (Double?) -> Void) -> Void) {
        self.send = send; self.location = location; self.bar = bar
    }

    package func scroll(dx: Int32, dy: Int32) {
        let pan = dx == 0 ? 0 : dx > 0 ? 0.3 : -0.3
        guard send(dx, dy), goesOn(Double(dx), Double(dy), pan), let delay = ratchet.moved(Double(abs(dx)) + Double(abs(dy))) else { return }
        ScrollRatchet.play(after: delay) { HapticEvents.shared.emit(WebCue.ratchet.event, pan: pan) }
    }
    /// False when what is scrolled is at its end that way.
    private func goesOn(_ dx: Double, _ dy: Double, _ pan: Double) -> Bool {
        let now = AppEngine.clock.now
        if now - scrolledAt > 0.4 { end.reset() }       // a new push: whatever was under the pointer before may not be now
        scrolledAt = now
        let free = end.scrolling(dx: dx, dy: dy)
        guard !asking, now - askedAt >= Self.every, let point = location() else { return free }
        asking = true; askedAt = now
        bar(point, abs(dy) >= abs(dx)) { [weak self] value in
            AppEngine.loop.post {
                guard let self else { return }
                self.asking = false
                if self.end.read(value, dx: dx, dy: dy) { HapticEvents.shared.emit(WebCue.edge.event, pan: pan) }
            }
        }
        return free
    }
}

/// The pure decision, apart from the system's calls: fed the scroll bar's readings, it says when the end is reached.
package struct ScrollEndState: Equatable {
    /// The direction (signs of dx, dy) the scroll is stuck in, nil while it moves.
    package private(set) var stuck: Direction?
    private var last: (value: Double, direction: Direction)?

    package struct Direction: Equatable {
        package var dx: Int, dy: Int
        package init(dx: Double, dy: Double) { self.dx = dx == 0 ? 0 : (dx > 0 ? 1 : -1); self.dy = dy == 0 ? 0 : (dy > 0 ? 1 : -1) }
    }

    package init() {}
    package static func == (a: ScrollEndState, b: ScrollEndState) -> Bool { a.stuck == b.stuck }

    /// Scrolling this way: false when it is known to be stuck at the end that way (no click).
    package mutating func scrolling(dx: Double, dy: Double) -> Bool {
        let now = Direction(dx: dx, dy: dy)
        if let stuck, stuck != now { self.stuck = nil; last = nil }
        return stuck == nil
    }

    /// A reading of the scroll bar (0 … 1) while scrolling this way, nil when there is none. True when the end is reached now.
    package mutating func read(_ value: Double?, dx: Double, dy: Double) -> Bool {
        let now = Direction(dx: dx, dy: dy)
        guard let value else { last = nil; return false }
        defer { last = (value, now) }
        let atExtreme = value <= 0.001 || value >= 0.999
        guard atExtreme, let last, last.direction == now, abs(last.value - value) < 0.0005 else {
            if !atExtreme { stuck = nil }
            return false
        }
        guard stuck == nil else { return false }
        stuck = now
        return true
    }

    package mutating func reset() { stuck = nil; last = nil }
}
