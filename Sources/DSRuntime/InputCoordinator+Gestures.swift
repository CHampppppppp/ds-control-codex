// InputCoordinator+Gestures.swift — CFG-INPUT（设计 4.1）：「按住一组」手势，在任何输入占用之前判断

import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil

/// Holds of a group (`hold:lsDown+rsDown@1.0`): every input held together for the stated time fires once;
/// letting go of any of them re-arms it. Pure: what is held and the time come from the caller.
///
/// A gesture with a trigger pulled to the end (`l2Full` / `r2Full`) puts the safety wall on that trigger while the
/// other inputs are held, as the built-in R3 + R2 does. One without a trigger has no wall; reaching its time is felt as
/// `gesture-confirmed` instead.
package struct GestureStage {
    package init() {}
    package struct Fired: Equatable {
        package let trigger: Bindings.Trigger, action: Configuration.Action
        package init(trigger: Bindings.Trigger, action: Configuration.Action) { self.trigger = trigger; self.action = action }
    }
    package struct Result: Equatable {
        package var fired: [Fired] = []
        /// Where the walls should be now (true: on).
        package var walls = (left: false, right: false)
        package static func == (a: Self, b: Self) -> Bool { a.fired == b.fired && a.walls == b.walls }
    }
    private var since: [Bindings.Trigger: Double] = [:]
    private var spent: Set<Bindings.Trigger> = []
    /// Sticks a gesture has pushed to the edge: they move nothing until back near the centre.
    package private(set) var hiddenSticks = (left: false, right: false)
    package var atRest: Bool { since.isEmpty && spent.isEmpty && hiddenSticks == (false, false) }

    /// A stick pushed to the edge: `ls` / `rs` and the direction it leans most, or nil short of `edge`.
    package static func edge(_ side: String, _ x: Float, _ y: Float, at edge: Float) -> String? {
        guard hypot(x, y) >= edge else { return nil }
        return side + (abs(x) > abs(y) ? (x > 0 ? "Right" : "Left") : (y > 0 ? "Up" : "Down"))
    }
    /// The inputs a group may name, held now: keys, R3, a trigger at or past `full`, a stick at or past `edge`
    /// (not while `sticks` is false: the wheel has them).
    package static func held(_ input: DesktopInput.Snapshot, r3: Bool, full: Float, edge: Float = 0.85, sticks: Bool = true) -> Set<String> {
        var down = Set(input.actualButtons.compactMap { TriggerStage.names[$0] })
        if r3 { down.insert("r3") }
        if input.l2 >= full { down.insert("l2Full") }
        if input.actualR2 >= full { down.insert("r2Full") }
        if sticks {
            if let name = Self.edge("ls", input.leftX, input.leftY, at: edge) { down.insert(name) }
            if let name = Self.edge("rs", input.rightX, input.rightY, at: edge) { down.insert(name) }
        }
        return down
    }

    /// Hides a stick once every stick a bound gesture names is at the edge (the rest of it need not be held yet), until
    /// it is back under `rest`: pushing to the edge for a gesture does not drag the cursor or scroll the page.
    package mutating func hide(_ input: inout DesktopInput.Snapshot, held: Set<String>, gestures: [(Bindings.Trigger, Configuration.Action)], rest: Float) {
        if hiddenSticks.left, hypot(input.leftX, input.leftY) < rest { hiddenSticks.left = false }
        if hiddenSticks.right, hypot(input.rightX, input.rightY) < rest { hiddenSticks.right = false }
        for (trigger, _) in gestures {
            let sticks = trigger.inputs.filter(Bindings.edges.contains)
            guard !sticks.isEmpty, Set(sticks).isSubset(of: held) else { continue }
            if sticks.contains(where: { $0.hasPrefix("ls") }) { hiddenSticks.left = true }
            if sticks.contains(where: { $0.hasPrefix("rs") }) { hiddenSticks.right = true }
        }
        if hiddenSticks.left { input.leftX = 0; input.leftY = 0 }
        if hiddenSticks.right { input.rightX = 0; input.rightY = 0 }
    }

    package mutating func receive(_ held: Set<String>, gestures: [(Bindings.Trigger, Configuration.Action)], holdTime: Double, at now: Double) -> Result {
        var result = Result()
        let known = Set(gestures.map(\.0))
        since = since.filter { known.contains($0.key) }; spent.formIntersection(known)
        for (trigger, action) in gestures {
            let inputs = Set(trigger.inputs)
            guard inputs.isSubset(of: held) else { since[trigger] = nil; spent.remove(trigger); continue }
            if spent.contains(trigger) { continue }
            let start = since[trigger] ?? now
            since[trigger] = start
            if now - start + 1e-9 >= (trigger.seconds ?? holdTime) {
                result.fired.append(.init(trigger: trigger, action: action))
                spent.insert(trigger); since[trigger] = nil
            }
        }
        // A wall while the rest of a not yet spent gesture is held: the trigger is the last thing to go down.
        for (trigger, _) in gestures where !spent.contains(trigger) {
            let inputs = Set(trigger.inputs)
            for (full, side) in [("l2Full", 0), ("r2Full", 1)] where inputs.contains(full) && inputs.subtracting([full]).isSubset(of: held) && inputs.count > 1 {
                if side == 0 { result.walls.left = true } else { result.walls.right = true }
            }
        }
        return result
    }
    package mutating func reset() { since = [:]; spent = []; hiddenSticks = (false, false) }
    /// Takes what is held now as spent: nothing already held fires until let go (after recording, reconnecting).
    package mutating func adopt(_ held: Set<String>, gestures: [(Bindings.Trigger, Configuration.Action)]) {
        since = [:]; spent = Set(gestures.map(\.0).filter { Set($0.inputs).isSubset(of: held) })
    }
}

extension InputCoordinator {
    /// Every hold of a group in effect now: the system ones (Global) and the ones in this Profile's combos.
    package var groupGestures: [(Bindings.Trigger, Configuration.Action)] {
        let gestures = configuration.input.gestures, triggers = configuration.triggers
        // Asked for at every report; two dictionaries that share their storage compare at once.
        if let known = knownGestures, known.gestures == gestures, known.triggers == triggers { return known.list }
        let list = configuration.input.groupGestures + triggers.filter { $0.key.group && $0.value != .none }
            .sorted { $0.key.key < $1.key.key }.map { ($0.key, $0.value) }
        knownGestures = (gestures, triggers, list)
        return list
    }

    /// What a group may name, held now, by this configuration's thresholds. While the wheel is open the sticks are its.
    package func heldInputs(_ input: DesktopInput.Snapshot, r3: Bool) -> Set<String> {
        GestureStage.held(input, r3: r3, full: Float(configuration.parameters.safeThreshold), edge: configuration.parameters.stickEdge, sticks: owner != .wheel)
    }

    /// Runs before the interface mode, the web layer and the wheel take the frame, and while desktop control is off, so
    /// the desktop switch and the stick lock always work. Returns the ordinary actions that fired (run as a combo's
    /// would, only while desktop control is on and nothing else holds the controller). A stick a gesture has pushed to
    /// the edge leaves `input` centred, so nothing after this moves the cursor or scrolls with it.
    package func runGestures(_ input: inout DesktopInput.Snapshot, at now: Double) -> [Configuration.Action] {
        host.confirmClaims(&input) // PICK-GUARD: a waiting confirmation's sticks and triggers reach no gesture
        let list = groupGestures
        guard !list.isEmpty || !gestureStage.atRest || gestureWalls != (false, false) else { return [] }
        let held = heldInputs(input, r3: input.actualR3 ?? session.r3Held)
        let raw = input, p = configuration.parameters
        gestureStage.hide(&input, held: held, gestures: list, rest: min(p.cursorDeadzone, p.scrollDeadzone))
        let input = raw
        let result = gestureStage.receive(held, gestures: list, holdTime: configuration.parameters.comboHoldTime, at: now)
        var ordinary: [Configuration.Action] = []
        for fired in result.fired {
            host.keyLog.record("判定 \(fired.trigger.label) 触发 \(fired.action.rawValue)")
            // PROFILE-VIEW §18: a hold of the keys page (`triggers`) plays its place's feel instead; a system action
            // keeps the confirmation and plays only a feel chosen for it.
            let place = configuration.triggers[fired.trigger] != nil ? "triggers." + fired.trigger.key : nil
            if place == nil || fired.action.system, !fired.trigger.inputs.contains(where: Bindings.fulls.contains) { emitEvent("gesture-confirmed") }
            if let place { feel(place) }
            switch fired.action {
            case .system_desktop: process(session.toggleDesktop(input, at: now), at: now)
            case .system_sticks: process(session.toggleSticks(input), at: now)
            case .system_showApp: showApp()
            case .system_webHints: summonWeb(input, at: now)
            case .system_wheel(let name): openWheel(name, holding: Set(fired.trigger.inputs), input, at: now)
            case .system_returnArm: break   // only ever L1 + a key (validated): the engine's own
            // FACTORY: both sticks open the keyboard and close it again, whoever holds the controller.
            case .keyboard_toggle where padKeyboard.isOpen || owner == .desktop: if session.state.enabled { toggleKeyboard(at: now) }
            default: if session.state.enabled, owner == .desktop { ordinary.append(fired.action) }
            }
        }
        var walls = result.walls
        if result.fired.contains(where: { $0.action == .system_desktop }) { walls = (false, false) }   // the switch drops them
        if walls.left != gestureWalls.left { process([.wall(.left, walls.left)], at: now) }
        if walls.right != gestureWalls.right { process([.wall(.right, walls.right)], at: now) }
        gestureWalls = walls
        return ordinary
    }
}
