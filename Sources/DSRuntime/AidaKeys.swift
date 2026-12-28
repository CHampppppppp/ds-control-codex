import DSConfig

/// AIDA's chat, and the first-run guide (`GuideFlow.reach`), under the controller. It is a chat as in any app, so the user's own
/// keys go on typing, deleting, breaking a line, speaking and switching apps in it; this takes only what moves around in the
/// window: ✕ ○, the directions, Options and both sticks, as DS Control's own Profile names them (`PadTranslator.Map`).
///
/// In front of the ordinary mappings, only while the window has the keyboard (`Reach`). A button is AIDA's when it goes down
/// alone; with another held it is a shortcut of the user's. Whose a press or a push is stays so until it is let go: the ○
/// that puts AIDA away is no right click in the app behind it.
package struct AidaKeys {
    /// `away`: the window has no keyboard. `edit`: a name is being written in it, only ✕ and ○ are the page's. `all`: the guide asks for one
    /// key after another, and none of them (PS excepted: held, it is the window's and the controller's own) does anything else.
    package enum Reach { case away, page, edit, all }
    private enum Owner { case aida, engine }
    private static let moves: Set<PadKey> = [.confirm, .back, .up, .down, .left, .right, .options]
    private static let edits: Set<PadKey> = [.confirm, .back]
    private static let holds: Set<DesktopInput.Button> = [.l1, .r1, .l3]

    package private(set) var on = false
    private var taken: Set<DesktopInput.Button> = [], passed: Set<DesktopInput.Button> = []
    private var left: Owner?, right: Owner?
    private var translator = PadTranslator()
    package init() {}

    /// `free`: nothing else of the engine's holds the controller (the switcher, a layer, the wheel, the floating keyboard).
    package mutating func receive(_ input: inout DesktopInput.Snapshot, reach: Reach, free: Bool, swap: Bool, map: () -> PadTranslator.Map, at now: Double) -> [PadMessage] {
        var out: [PadMessage] = []
        if reach == .away {
            if on { out.append(.mode(active: false, surface: .aida, swapConfirm: swap)) }
            on = false
        } else if !on || translator.swapConfirm != swap {
            on = true
            translator = PadTranslator(); translator.swapConfirm = swap; translator.begin(.init(), at: now)
            out.append(.mode(active: true, surface: .aida, swapConfirm: swap))
            pass(input)
        }
        let held = input.actualButtons
        taken.formIntersection(held); passed.formIntersection(held)
        var own = PadTranslator.Map()
        if on {
            own = map()
            own.buttons = own.buttons.filter { (reach == .edit ? Self.edits : Self.moves).contains($0.value) }
            own.l2 = nil; own.r2 = nil
            if reach == .edit { own.stick = false; own.scroll = false }
        }
        let clear = on && free && held.isDisjoint(with: Self.holds) && input.actualR3 != true
            && input.l2 < WebLayer.triggerRest && input.actualR2 < WebLayer.triggerRest
        let all = on && free && reach == .all
        for button in held.subtracting(taken).subtracting(passed) {
            if passed.isEmpty, all ? button != .home : clear && own.buttons[button] != nil { taken.insert(button) } else { passed.insert(button) }
        }
        var mine = DesktopInput.Snapshot(buttons: taken)
        Self.stick(&input.leftX, &input.leftY, &left, rest: WebLayer.stickRecentre, takes: clear && own.stick) { mine.leftX = $0; mine.leftY = $1 }
        Self.stick(&input.rightX, &input.rightY, &right, rest: WebLayer.scrollDead, takes: clear && own.scroll) { mine.rightX = $0; mine.rightY = $1 }
        if all { input.l2 = 0; input.r2 = 0; if input.physicalR2 != nil { input.physicalR2 = 0 } }
        input.buttons.subtract(taken)
        if let physical = input.physicalButtons { input.physicalButtons = physical.subtracting(taken) }
        guard on else { return out }
        translator.map = own
        let keys = translator.receive(mine, at: now)
        out += keys.events.map { .key($0) }
        if let scroll = keys.scroll { out.append(.scroll(dx: scroll.dx, dy: scroll.dy)) }
        return out
    }
    /// A sample this does not get to judge (voice has the controller): what is down in it is not a press of AIDA's.
    package mutating func pass(_ input: DesktopInput.Snapshot) {
        passed.formUnion(input.actualButtons.subtracting(taken))
        if left == nil, Self.pushed(input.leftX, input.leftY, WebLayer.stickRecentre) { left = .engine }
        if right == nil, Self.pushed(input.rightX, input.rightY, WebLayer.scrollDead) { right = .engine }
    }

    private static func pushed(_ x: Float, _ y: Float, _ rest: Float) -> Bool { (x * x + y * y).squareRoot() > rest }
    private static func stick(_ x: inout Float, _ y: inout Float, _ owner: inout Owner?, rest: Float, takes: Bool, _ give: (Float, Float) -> Void) {
        if !pushed(x, y, rest) { owner = nil } else if owner == nil { owner = takes ? .aida : .engine }
        // On its way out, before it counts as a push, it moves nothing behind the window either.
        guard owner == .aida || owner == nil && takes else { return }
        if owner == .aida { give(x, y) }
        x = 0; y = 0
    }
}
