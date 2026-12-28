import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil

/// TSK-WHEEL / CFG-WHEEL: a skill wheel. L2+R2 to the end (or a recorded gesture, by name) opens droplets at the cursor
/// or the screen's centre; either stick picks one (the one pushed further); letting go of a trigger runs it (release
/// mode); in either mode the confirm key (✕ as shipped) runs it and ○ cancels; click mode also runs it on a press of the
/// stick in use. A droplet may be a folder (up to `depth` levels).
/// Every wheel's settings come from `Configuration.Wheels` (`Configuration+Wheel.swift`).
/// Pure: time comes from the caller. Sits in front of `TriggerStage`, and hides the triggers and both sticks from
/// everything behind it while open (and until each is let go), so neither the cursor nor scrolling reacts; it keeps the
/// confirm and cancel keys (click mode: every button) to itself while open, and each one until it is let go.
package struct SkillWheel {
    package init() {}
    /// AC-CORE: the places and droplets are the configuration's (`WheelSlot`, `WheelCell` in DSConfig).
    package typealias Slot = WheelSlot
    package typealias Cell = WheelCell
    package enum Event: Equatable {
        case opened
        case picked(Slot?)        // the stick now points at this slot (nil: at none)
        case entered(Slot)        // a folder opened in place
        case left                 // back from a folder one level
        case fired(Configuration.Action)
        /// HOP-WHEEL: a computer was chosen: what `HopWheel` calls it (nil: it is not linked).
        case hopped(String?)
        case closed
    }
    package enum Stick: Equatable { case left, right }
    package struct Result {
        package var input: DesktopInput.Snapshot
        package var events: [Event] = []
        /// CFG-TRIGGER: both triggers are on their way to open the wheel.
        package var approaching = false
        package init(input: DesktopInput.Snapshot, events: [Event] = []) { self.input = input; self.events = events }
    }

    /// The shipped timing (`Configuration.Wheels.Timing()` holds the same).
    package static let pickAt = 0.5, noneUnder = 0.3, folderAfter = 0.3, backAfter = 0.2
    /// With both sticks allowed, the other stick takes over only once it is this much further out (no flicking back
    /// and forth while both are pushed about the same).
    package static let switchMargin = 0.15

    /// CFG-CORE: how the wheel is opened (both triggers pulled to the end) is `WheelOpenGesture`, in
    /// `InputCoordinator+Wheel.swift`, with the `receive` that puts the two together. This file is the wheel once open.
    package var gesture = WheelOpenGesture()
    package private(set) var isOpen = false
    /// Which wheel is open.
    package private(set) var wheel = Configuration.Wheels.main
    /// The open wheel's settings (refreshed every frame while open; per-app droplets come with the frame).
    package private(set) var spec = Configuration.Wheels.Spec(open: .triggers)
    /// The folders entered, outermost first.
    package private(set) var folders: [Slot] = []
    /// HOP-WHEEL: what a droplet of `computers` holds now (`InputHost.computers`).
    package var computers = HopWheel()
    /// The computers are shown: their places are their own (`HopWheel.slots`), not the wheel's.
    package private(set) var showsComputers = false
    /// Places on the level shown.
    package var slots: Int { showsComputers ? computers.slots : spec.slots }
    /// The folder shown now (nil: the first level).
    package var folder: Slot? { folders.last }
    package private(set) var selected: Slot?
    /// The stick that picks now (nil until one is pushed).
    package private(set) var steering: Stick?
    private var selectedSince = 0.0, centredSince: Double?, lastActivity = 0.0
    private var hiddenSticks = (left: false, right: false)
    private var hiddenButtons: Set<DesktopInput.Button> = []
    private var lastButtons: Set<DesktopInput.Button> = [], lastR3 = false
    /// This frame's claimed buttons belong to the wheel (open at the start of the frame, even if it closed in it).
    private var claimsFrame = false
    /// The right stick stays hidden from the moment the wheel opens until it is back near the centre (so does the left).
    package var stickHidden: Bool { hiddenSticks.right }
    package var sticksHidden: (left: Bool, right: Bool) { hiddenSticks }

    /// Opens a wheel at once (the gesture calls this; so can any other way of opening it, e.g. `system_wheel:<name>`).
    /// B5 (issue #14): the wheel's settings are taken now, not on the next frame, so the `.opened` the panel draws from
    /// already has the wheel's own number of places (8 showed as 6 until the stick moved).
    package mutating func open(_ name: String = Configuration.Wheels.main, wheels: Configuration.Wheels, at now: Double) -> [Event] {
        spec = wheels.spec(name) ?? Configuration.Wheels.Spec()
        isOpen = true; wheel = name; folders = []; showsComputers = false; selected = nil; centredSince = nil; steering = nil
        hiddenSticks = (true, true); lastActivity = now
        return [.opened]
    }
    /// Lets go: runs what is selected (if it is an action) and closes.
    package mutating func release(cells: [Slot: Cell]) -> [Event] {
        var events: [Event] = []
        if let selected, let cell = level(cells)[selected], !Self.opens(cell) { events.append(run(selected, cell)) }
        return events + close()
    }

    /// Disconnect, lock, a profile switch, a menu: the wheel closes and nothing runs.
    package mutating func cancel() -> [Event] { isOpen ? close() : [] }

    package mutating func close() -> [Event] {
        isOpen = false; folders = []; showsComputers = false; selected = nil; centredSince = nil; steering = nil
        return [.closed]
    }
    package func level(_ cells: [Slot: Cell]) -> [Slot: Cell] {
        var here = computers.adding(to: cells, places: spec.places)
        for slot in folders {
            switch here[slot]?.content {
            case .folder(let inner): here = inner
            case .action(.computers): return computers.cells
            default: return here
            }
        }
        return here
    }
    /// A folder, or the computers: resting on it opens it, and letting go on it runs nothing.
    package static func opens(_ cell: Cell) -> Bool {
        switch cell.content { case .folder, .action(.computers): true; case .action: false }
    }
    private func run(_ slot: Slot, _ cell: Cell) -> Event {
        if showsComputers { return .hopped(computers.ids[slot]) }
        if case .action(let action) = cell.content { return .fired(action) }
        return .fired(.none)
    }
    package mutating func leaveLevel() { folders.removeLast(); showsComputers = false; selected = nil; centredSince = nil }
    private mutating func enter(_ slot: Slot, _ cell: Cell) -> Event {
        folders.append(slot); selected = nil; centredSince = nil; showsComputers = cell.content == .action(.computers)
        return .entered(slot)
    }

    /// One frame of an open wheel. `triggersLetGo`: the opening gesture says a trigger was let go (release mode runs the
    /// pick then; click mode lets the wheel stay, and starts counting towards its timeout).
    /// In either mode the confirm key (`confirmKey`, ✕ as shipped) runs the highlighted droplet or opens its folder, and
    /// the cancel key (○; ✕ when ○ confirms) closes the wheel (maintainer 2026-11-25).
    package mutating func follow(_ raw: DesktopInput.Snapshot, wheels: Configuration.Wheels, triggersLetGo: Bool, at now: Double) -> [Event] {
        guard isOpen else { return [] }
        spec = wheels.spec(wheel) ?? Configuration.Wheels.Spec()
        let cells = wheels.cells(wheel)
        claimsFrame = true
        let pressed = raw.buttons.subtracting(lastButtons), r3 = raw.actualR3 == true && !lastR3
        if pressed.contains(spec.confirmKey.cancel) { return close() }
        if pressed.contains(spec.confirmKey.button) { let events = click(cells, at: now); if !events.isEmpty { return events } }
        if spec.confirm == .release, triggersLetGo { return release(cells: cells) }
        let aim = aim(raw)
        if spec.confirm == .click {
            if !pressed.isEmpty || r3 || aim.length >= spec.timing.noneUnder || !triggersLetGo { lastActivity = now }
            let stickPressed = steering == .left ? pressed.contains(.l3) : steering == .right ? r3 : false
            if stickPressed { return click(cells, at: now) }
            if now - lastActivity >= spec.timing.clickTimeout { return close() }
        }
        return steer(x: aim.x, y: aim.y, length: aim.length, cells: cells, at: now)
    }

    /// The confirm key (or, in click mode, the stick in use): runs the selected action, or opens the selected folder.
    /// Nothing selected: nothing happens.
    private mutating func click(_ cells: [Slot: Cell], at now: Double) -> [Event] {
        lastActivity = now
        guard let selected, let cell = level(cells)[selected] else { return [] }
        return Self.opens(cell) ? [enter(selected, cell)] : [run(selected, cell)] + close()
    }

    /// Which stick picks, and where it points. Both allowed: the one pushed further, with `switchMargin` hysteresis.
    private mutating func aim(_ raw: DesktopInput.Snapshot) -> (x: Double, y: Double, length: Double) {
        let left = (x: Double(raw.leftX), y: Double(raw.leftY)), right = (x: Double(raw.rightX), y: Double(raw.rightY))
        let l = hypot(left.x, left.y), r = hypot(right.x, right.y), floor = spec.timing.noneUnder
        switch spec.sticks {
        case .left: steering = .left
        case .right: steering = .right
        case .both:
            if let current = steering {
                let mine = current == .left ? l : r, other = current == .left ? r : l
                if other >= floor, mine < floor || other > mine + Self.switchMargin { steering = current == .left ? .right : .left }
            } else if max(l, r) >= floor { steering = l > r ? .left : .right }
        }
        switch steering {
        case .left: return (left.x, left.y, l)
        case .right: return (right.x, right.y, r)
        case nil: return (0, 0, 0)
        }
    }

    private mutating func steer(x: Double, y: Double, length: Double, cells: [Slot: Cell], at now: Double) -> [Event] {
        var events: [Event] = []
        let here = level(cells), t = spec.timing
        // Inside a folder, resting in the centre goes back a level; sweeping through it does not.
        if !folders.isEmpty, length < t.noneUnder {
            if let since = centredSince, now - since >= t.backAfter {
                leaveLevel()
                return [.left]
            }
            if centredSince == nil { centredSince = now }
        } else { centredSince = nil }

        var next = selected
        if length < t.noneUnder { next = nil }
        else if length >= t.pickAt {
            let angle = atan2(y, x) * 180 / .pi
            let slots = slots, nearest = Slot.layout(slots).min { Self.distance(angle, $0.angle(in: slots)) < Self.distance(angle, $1.angle(in: slots)) }!
            next = here[nearest] == nil ? nil : nearest
        }
        if next != selected { selected = next; selectedSince = now; events.append(.picked(next)) }

        // Release mode: resting on a folder opens it. Click mode opens folders with a click.
        if spec.confirm == .release, let selected, let cell = here[selected], Self.opens(cell), now - selectedSince >= t.folderAfter {
            events.append(enter(selected, cell))
        }
        return events
    }
    private static func distance(_ a: Double, _ b: Double) -> Double { let d = abs(a - b).truncatingRemainder(dividingBy: 360); return d > 180 ? 360 - d : d }

    /// After the frame: hides both sticks while open and until each is back near the centre, and every button the wheel
    /// claims (`claimedButtons`) pressed while open until it is let go, even once the wheel has closed. `input` is the
    /// frame as it leaves the wheel.
    package mutating func hide(_ input: inout DesktopInput.Snapshot) {
        let floor = spec.timing.noneUnder, buttons = input.buttons
        if !isOpen {
            if Double(hypot(input.leftX, input.leftY)) < floor { hiddenSticks.left = false }
            if Double(hypot(input.rightX, input.rightY)) < floor { hiddenSticks.right = false }
        }
        if hiddenSticks.left { input.leftX = 0; input.leftY = 0 }
        if hiddenSticks.right { input.rightX = 0; input.rightY = 0 }
        if claimsFrame || isOpen { hiddenButtons.formUnion(buttons.intersection(claimedButtons)) }
        claimsFrame = false
        hiddenButtons.formIntersection(buttons)
        input.buttons.subtract(hiddenButtons)
        input.physicalButtons?.subtract(hiddenButtons)
        lastButtons = buttons; lastR3 = input.actualR3 == true
    }
    /// The buttons an open wheel keeps to itself: in click mode every one; in release mode the confirm and cancel keys.
    package var claimedButtons: Set<DesktopInput.Button> {
        spec.confirm == .click ? Set(DesktopInput.Button.allCases) : [spec.confirmKey.button, spec.confirmKey.cancel]
    }

    /// The old call shape: only the main wheel, as shipped, with these droplets.
    package mutating func receive(_ raw: DesktopInput.Snapshot, cells: [Slot: Cell], at now: Double) -> Result {
        receive(raw, wheels: .init(main: cells), at: now)
    }
    /// L2 + R2 bound as shipped: it opens the wheel marked `open: triggers` (`Desktop.InputCoordinator.wheelOpening`).
    package mutating func receive(_ raw: DesktopInput.Snapshot, wheels: Configuration.Wheels, at now: Double) -> Result {
        receive(raw, wheels: wheels, at: now, opening: wheels.opener)
    }

    /// CFG-WHEEL: the voice-coil event a wheel event plays (`Names.wheel`); `previous` is the event just before (a
    /// close right after a fire is not a cancel).
    package static func cue(for event: Event, after previous: Event?) -> String? {
        switch event {
        case .opened: "wheel-open"
        case .picked(let slot): slot == nil ? nil : "wheel-pick"
        case .entered: "wheel-folder"
        case .left: "wheel-back"
        case .fired, .hopped: "wheel-fire"
        case .closed: previous.map { switch $0 { case .fired, .hopped: true; default: false } } == true ? nil : "wheel-cancel"
        }
    }
}
