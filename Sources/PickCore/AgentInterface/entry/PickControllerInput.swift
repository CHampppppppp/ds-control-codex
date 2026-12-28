// PICK-EGO entry: controller frames during an Agent session → a decision (approve, deny, take over, navigate).
import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL

extension AgentPickService {
    // MARK: Controller Frame Intercept (Confirm / Guide / `Create + Options` Emergency Takeover)

    package func receive(_ input: inout DesktopInput.Snapshot, at time: Double, enabled: Bool) {
        let actual = input.actualButtons
        let pressed = actual.subtracting(lastButtons)
        lastButtons = actual
        lastGuideStickDeflected = hypot(input.leftX, input.leftY) >= timing.guideStickRecentre

        // Hide buttons swallowed by an earlier confirm/guide/takeover press until physically released
        if !swallowedButtons.isEmpty {
            swallowedButtons.formIntersection(actual)
            if !swallowedButtons.isEmpty {
                input.buttons.subtract(swallowedButtons)
                if input.physicalButtons != nil { input.physicalButtons?.subtract(swallowedButtons) }
            }
        }

        // B1: the emergency stop works whether or not the controller layer is enabled.
        if Self.takeoverChord.isSubset(of: actual), takeOver(&input) { return }
        let (confirmBtn, cancelBtn) = choiceButtons()
        if enabled, pressed.contains(cancelBtn), let session = active, deny(session, &input) { return }
        // ○ during a `dsctl go` run with nothing asked: "wait", the run stops after the line in hand.
        if pressed.contains(cancelBtn), let stop = scriptPersonStop {
            swallow(cancelBtn, in: &input)
            stop()
            return
        }
        guard enabled, let session = active else { return }

        switch session.kind {
        case let .confirm(entry, action, text, _):
            if pressed.contains(confirmBtn) { swallow(confirmBtn, in: &input); approveElement(session, entry: entry, action: action, text: text) }
        case let .guide(candidates, action, text, why, selectedIndex):
            // While `guide` is open, the controller drives the selection layer instead of desktop cursor/keys.
            defer { stripAllControls(&input) }
            if pressed.contains(confirmBtn) {
                swallow(confirmBtn, in: &input)
                chooseGuided(session, candidates: candidates, action: action, text: text, selectedIndex: selectedIndex)
            } else if let dir = directionPressed(pressed: pressed, leftX: input.leftX, leftY: input.leftY) {
                moveGuideSelection(direction: dir, session: session, candidates: candidates, action: action, text: text, why: why, current: selectedIndex)
            }
        case let .confirmInput(req, _), let .guideInput(req, _):
            if pressed.contains(confirmBtn) { swallow(confirmBtn, in: &input); approveInput(session, request: req) }
        case let .confirmDrag(plan, _):
            if pressed.contains(confirmBtn) { swallow(confirmBtn, in: &input); approveDrag(session, plan: plan) }
        case .preparing, .executing, .directLingering, .scrolling, .directPending, .inputPending, .dragPending:
            break
        }
    }

    package func directionPressed(pressed: Set<DesktopInput.Button>, leftX: Float, leftY: Float) -> PickRules.Direction? {
        if pressed.contains(.up) { return .up }
        if pressed.contains(.down) { return .down }
        if pressed.contains(.left) { return .left }
        if pressed.contains(.right) { return .right }

        let mag = hypot(leftX, leftY)
        if mag < timing.guideStickRecentre {
            guideStickNeedsCentre = false
            return nil
        }
        guard !guideStickNeedsCentre, mag >= timing.guideStickPush else { return nil }
        guideStickNeedsCentre = true
        if abs(leftX) >= abs(leftY) {
            return leftX > 0 ? .right : .left
        } else {
            return leftY > 0 ? .down : .up
        }
    }

    package func moveGuideSelection(
        direction: PickRules.Direction,
        session: ActiveSession,
        candidates: [String],
        action: String,
        text: String?,
        why: String,
        current: Int
    ) {
        let rects = session.snapshot.entries.map(\.rect)
        guard let next = PickRules.pickNext(rects, current: current, direction: direction) else {
            let wallPan = direction == .left ? -0.8 : (direction == .right ? 0.8 : 0)
            emitWebCue(.wall, wallPan)
            return
        }
        active?.kind = .guide(candidates: candidates, action: action, text: text, why: why, selectedIndex: next)
        let pan = panForEntry(session.snapshot.entries[next], in: session.snapshot)
        emitWebCue(.select, pan)
        drawGuide(token: session.token, snapshot: session.snapshot, candidates: candidates, action: action, text: text, why: why, selectedIndex: next, openWeb: false)
    }


    package func swallow(_ button: DesktopInput.Button, in input: inout DesktopInput.Snapshot) {
        swallowedButtons.insert(button)
        input.buttons.remove(button)
        input.physicalButtons?.remove(button)
    }

    package func swallowChord(_ buttons: Set<DesktopInput.Button>, in input: inout DesktopInput.Snapshot) {
        swallowedButtons.formUnion(buttons)
        input.buttons.subtract(buttons)
        input.physicalButtons?.subtract(buttons)
    }

    package func stripAllControls(_ input: inout DesktopInput.Snapshot) {
        input.buttons.removeAll()
        input.physicalButtons = []
        input.leftX = 0; input.leftY = 0
        input.rightX = 0; input.rightY = 0
        input.l2 = 0; input.r2 = 0; input.physicalR2 = 0
    }
}
