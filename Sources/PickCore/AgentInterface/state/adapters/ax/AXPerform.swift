// PICK-PAD (design §2.5) / PICK-EGO: the AX adapter's actions. The AX action first; when it is missing or fails, a
// real click at the element's centre, reported as a `PickFallback` (never silent). AX thread, like `AXSource`.
import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL

extension AXSource {
    // MARK: shared steps

    package func sendClick(_ point: CGPoint, _ right: Bool, _ afterClick: @escaping () -> Void) {
        if let clickAsync { clickAsync(point, right, afterClick) } else { click(point, right); afterClick() }
    }

    package func sendText(_ text: String, _ mode: PickTextMode, _ collapse: Bool, _ afterTyped: @escaping () -> Void) {
        if let enterTextAsync { enterTextAsync(text, mode, collapse, afterTyped) } else { enterText(text, mode, collapse); afterTyped() }
    }

    /// The centre of `found`'s visible rect → one hit test (D1) → a real click there → the fallback that says so.
    /// Something else on top, or the centre off every screen: no click, `refuse` says so.
    package func clickCentre(_ found: AXReader<T>.Found, right: Bool = false, _ code: PickFallback.Code, _ reason: PickFallback.Reason,
                     refuse: @escaping (Outcome) -> Void, _ then: @escaping (PickFallback) -> Void) {
        let centre = CGPoint(x: found.rect.midX, y: found.rect.midY)
        switch hitTestNow(found, screens: session?.screens ?? []) {
        case .obscured(let by):
            var outcome = Outcome.refused(.obscured)
            outcome.obscuredBy = by
            refuse(outcome)
            return
        case .offscreen:
            refuse(.refused(.offscreen))
            return
        case .ok, .failed:
            break
        }
        sendClick(centre, right) { then(PickFallback(code: code, reason: reason, point: centre)) }
    }

    /// `AXFocused`, or a click at the centre when the app refuses it.
    package func focusOrClick(_ found: AXReader<T>.Found, _ done: @escaping (Outcome) -> Void) {
        if transport.setBool(found.node, .focused, true) { done(.init(done: .focused)); return }
        clickCentre(found, .clickToFocus, .focusNotSettable, refuse: done) { done(.init(done: .focused, fallbacks: [$0])) }
    }

    /// After a press: the next read looks for a menu the press opened (and says it read that menu).
    private func markPostPressMenuCheck() {
        guard var s = session else { return }
        if s.agentOpenedMenu { s.menu = nil; s.agentOpenedMenu = false }
        s.checkOpenMenuOnNextRead = true
        session = s
    }

    /// Looks for a menu of `pid` every `menuPoll` for `menuWait`. `requireItems`: a menu counts only when a read of it
    /// finds items (the Agent's own-menu check); otherwise any menu counts (the person's □). nil: none within the wait.
    package func pollMenu(pid: ProcessID, requireItems: Bool, _ done: @escaping (T.Node?) -> Void) {
        func look(_ waited: Double) {
            guard let s = session, s.pid == pid else { return }
            if let menu = menu(of: pid), !requireItems || !reader.read(root: menu, screens: s.screens).found.isEmpty {
                done(menu); return
            }
            guard waited + timing.menuPoll <= timing.menuWait + 1e-9 else { done(nil); return }
            executor.after(timing.menuPoll) { look(waited + self.timing.menuPoll) }
        }
        look(0)
    }

    // MARK: actions

    /// ✕: a field gets the focus, the rest `AXPress`; when that is missing or fails, a click at the centre.
    package func activate(_ identity: Int, _ done: @escaping (Outcome) -> Void) {
        executor.async { [self] in
            guard let found = session?.found[identity] else { done(.staleElement); return }
            if found.kind == .input { focusOrClick(found, done); return }
            if found.hasPress, transport.perform(found.node, .press) {
                markPostPressMenuCheck()
                done(.init(done: .pressed))
                return
            }
            clickCentre(found, .clickToPress, found.hasPress ? .pressFailed : .pressMissing, refuse: done) { [self] fallback in
                markPostPressMenuCheck()
                done(.init(done: .pressed, fallbacks: [fallback]))
            }
        }
    }

    /// PICK-AGENT: runs a specific `PickElement.Action` (`press`, `focus`, `menu`, `increment`, `decrement`).
    /// For `.menu`, only the element's own Accessibility menu is opened — never a coordinate right-click substitute,
    /// and never a web page's generic context menu.
    package func performAction(_ proof: Announced, _ action: PickElement.Action, identity: Int, _ done: @escaping (Outcome) -> Void) {
        switch action {
        case .press: activate(identity, done)
        case .menu: openOwnMenu(identity, done)
        case .focus:
            executor.async { [self] in
                guard let found = session?.found[identity] else { done(.staleElement); return }
                focusOrClick(found, done)
            }
        case .increment, .decrement:
            executor.async { [self] in
                guard let found = session?.found[identity] else { done(.staleElement); return }
                let ok = transport.perform(found.node, action == .increment ? UIAction.increment : .decrement)
                done(ok ? .init(done: .pressed) : .refused(.stepFailed))
            }
        }
    }

    /// Agent-side `menu`: strictly opens only this element's own menu (`AXShowMenu`) and verifies a real `AXMenu` with
    /// items appeared; never synthesizes a coordinate right-click. In web content only a menu button's own menu.
    private func openOwnMenu(_ identity: Int, _ done: @escaping (Outcome) -> Void) {
        executor.async { [self] in
            guard let found = session?.found[identity], let pid = session?.pid else { done(.staleElement); return }
            if isWebEngine(pid), found.role != .menuButton { done(.refused(.webContentMenu)); return }
            guard found.hasShowMenu else { done(.refused(.showMenuMissing)); return }
            guard transport.perform(found.node, .showMenu) else { done(.refused(.showMenuFailed)); return }
            pollMenu(pid: pid, requireItems: true) { [self] menu in
                guard let menu else { done(.refused(.menuNotSeen)); return }
                session?.menu = menu
                session?.agentOpenedMenu = true
                done(.init(done: .menu))
            }
        }
    }

    /// The app embeds a web engine: switched on by `prepare`, or detected without writing.
    package func isWebEngine(_ pid: ProcessID) -> Bool { switched.contains(pid) || chromium(pid) || needsPrepare(pid) }

    /// □: `AXShowMenu` (or a right click), then the menu that opened becomes what is read. `done` gets the menu's
    /// items, or nil when no menu showed up within `menuWait` (the session stays on the window).
    package func showMenu(_ identity: Int, _ done: @escaping (Outcome, PickSnapshot?) -> Void) {
        executor.async { [self] in
            guard let found = session?.found[identity], let pid = session?.pid else { done(.staleElement, nil); return }
            let readMenu: (Outcome) -> Void = { [self] outcome in
                pollMenu(pid: pid, requireItems: false) { [self] menu in
                    guard let menu else { done(outcome, nil); return }
                    session?.menu = menu
                    session?.agentOpenedMenu = false
                    done(outcome, read())
                }
            }
            if !menuByClick, found.hasShowMenu, transport.perform(found.node, .showMenu) { readMenu(.init(done: .menu)); return }
            clickCentre(found, right: true, .rightClickForMenu, found.hasShowMenu ? .showMenuFailed : .showMenuMissing,
                        refuse: { done($0, nil) }) { [self] in
                readMenu(.init(done: .menu, fallbacks: menuByClick ? [] : [$0]))
            }
        }
    }

    /// The menu closed (Esc, or it went away): read the window again.
    package func leaveMenu(_ done: @escaping (PickSnapshot?) -> Void) {
        executor.async { [self] in
            guard session != nil else { done(nil); return }
            session?.menu = nil
            session?.agentOpenedMenu = false
            done(read())
        }
    }

    /// The enclosing scroll area's scroll bar positions (0 top / left … 1 bottom / right), nil when there is none to ask.
    package func scrollPosition(_ identity: Int, _ done: @escaping (PickScroll?) -> Void) {
        executor.async { [self] in
            guard let area = session?.found[identity]?.scrollArea else { done(nil); return }
            func value(_ name: UIAttribute) -> Double? {
                (try? transport.element(area, name)).flatMap { $0 }.flatMap { (try? transport.number($0, .value)) ?? nil }
            }
            let position = PickScroll(vertical: value(.verticalScrollBar), horizontal: value(.horizontalScrollBar))
            done(position.vertical == nil && position.horizontal == nil ? nil : position)
        }
    }
}
