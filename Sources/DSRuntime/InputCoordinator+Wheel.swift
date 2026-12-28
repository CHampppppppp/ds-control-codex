import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil

/// CFG-CORE · 输入 (INPUT): how the skill wheel is opened, and the step that joins the gesture to the wheel.
///
/// Pull L2 and R2 to the end together with nothing else held: the wheel opens. Each trigger must come back under
/// `rearmAt` before it can open the wheel again, and stays hidden from everything behind (zero) from the moment the
/// wheel opens until it is let go that far. Letting either go past `letGoAt` closes the wheel (and runs the pick).
/// A change to how the wheel opens is made here; what the wheel does once open is `SkillWheel.swift`.
package struct WheelOpenGesture {
    package init() {}
    package static let openAt: Float = 0.92, letGoAt: Float = 0.5, rearmAt: Float = 0.2
    private var armed = (l2: true, r2: true)
    private var hidden = (l2: false, r2: false)

    /// Takes in this frame; true when the wheel should open now.
    package mutating func shouldOpen(_ raw: DesktopInput.Snapshot, isOpen: Bool, hasCells: Bool) -> Bool {
        if raw.l2 < Self.rearmAt { armed.l2 = true; if !isOpen { hidden.l2 = false } }
        if raw.r2 < Self.rearmAt { armed.r2 = true; if !isOpen { hidden.r2 = false } }
        guard !isOpen, armed.l2, armed.r2, raw.l2 >= Self.openAt, raw.r2 >= Self.openAt, raw.buttons.isEmpty,
              raw.actualR3 != true, !raw.l2IsVoice, !raw.r2IsVoice, hasCells else { return false }
        armed = (false, false); hidden = (true, true)
        return true
    }
    /// CFG-TRIGGER: both triggers pulled past `rearmAt` on their way to open the wheel (the `wheel-approach` trigger use).
    package func approaching(_ raw: DesktopInput.Snapshot, isOpen: Bool, hasCells: Bool) -> Bool {
        !isOpen && armed.l2 && armed.r2 && raw.l2 >= Self.rearmAt && raw.r2 >= Self.rearmAt && raw.buttons.isEmpty && hasCells && !raw.l2IsVoice && !raw.r2IsVoice
    }
    /// Either trigger let go far enough: the open wheel closes.
    package func letGo(_ raw: DesktopInput.Snapshot) -> Bool { raw.l2 < Self.letGoAt || raw.r2 < Self.letGoAt }
    /// Zeroes the triggers this gesture is holding back.
    package func hide(_ input: inout DesktopInput.Snapshot) {
        if hidden.l2 { input.l2 = 0 }
        if hidden.r2 { input.r2 = 0; if input.physicalR2 != nil { input.physicalR2 = 0 } }
    }
}

extension SkillWheel {
    package static var openAt: Float { WheelOpenGesture.openAt }
    package static var letGoAt: Float { WheelOpenGesture.letGoAt }
    package static var rearmAt: Float { WheelOpenGesture.rearmAt }

    /// One frame: the gesture may open a wheel; an open wheel follows the frame (`follow`: sticks, confirm mode, folders)
    /// and hides what it holds (`hide`), both in `SkillWheel.swift` (CFG-WHEEL).
    /// CFG-INPUT: `opening` is the wheel L2 + R2 opens (nil: that gesture is not bound, see `Desktop.wheelOpening`). A
    /// wheel a hold of a group opened (`InputCoordinator.openWheel`) passes `heldOpen` instead of the triggers: letting
    /// that group go counts as letting the triggers go.
    package mutating func receive(_ raw: DesktopInput.Snapshot, wheels: Configuration.Wheels, at now: Double, opening: String?, heldOpen: Bool? = nil) -> Result {
        var result = Result(input: raw)
        let hasCells = opening.map { !wheels.cells($0).isEmpty || computers.lent != nil } ?? false
        let wasOpen = isOpen
        if let opening, gesture.shouldOpen(raw, isOpen: isOpen, hasCells: hasCells) {
            result.events += open(opening, wheels: wheels, at: now)
        } else if wasOpen {
            result.events += follow(raw, wheels: wheels, triggersLetGo: heldOpen.map { !$0 } ?? gesture.letGo(raw), at: now)
        }
        result.approaching = opening != nil && gesture.approaching(raw, isOpen: isOpen, hasCells: hasCells)   // CFG-TRIGGER
        gesture.hide(&result.input)
        hide(&result.input)
        return result
    }
}
