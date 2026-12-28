// PICK-PAD (design §2.3): picking in any app, the main-thread side. The web layer (`WebLayer`) is the same; when the
// app in front is not a browser, `WebControl` hands its commands here. Everything AX happens on the AX thread
// (`PickSourcing`); this side only holds snapshots, the selection, the highlight and the cues, so the input thread
// never waits on another app.
import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL

package final class PickControl {
    package struct Timing: Equatable {
        /// Supervisor change 4: a scroll burst has ended when no scroll came for this long; then one more read.
        package var scrollSettle = 0.15
        /// The fallback's dull tap comes first; the cue of what happened follows after this.
        package var fallbackLead = 0.07
    }

    package init() {}

    package var source: PickSourcing? { didSet { hook() } }
    package var overlay: PickOverlay?
    package var timing = Timing()
    package var play: (WebCue, Double) -> Void = { _, _ in }
    package var log: (String) -> Void = { print($0) }
    package var highlight: () -> String = { Configuration.live.appearance.web }
    package var swapConfirm: () -> Bool = { Configuration.live.parameters.swapConfirm }
    package var screens: () -> [CGRect] = { [] }
    package var onMain: (@escaping () -> Void) -> Void = { AppEngine.loop.post($0) }
    package var after: (Double, @escaping () -> Void) -> Void = { _ = AppEngine.loop.schedule(after: $0, $1) }
    package var scroll: (Double, Double, CGPoint) -> Void = { _, _, _ in }
    package var escape: () -> Void = {}
    // The screens, a real scroll and a real Esc are the system's: nothing until the app gives them.
    package var ownPid = ProcessInfo.processInfo.processIdentifier
    package var isBrowser: (String?) -> Bool = { WebBrowsers.contains($0) }
    /// Closes the layer in the coordinator, sending nothing back here.
    package var drop: () -> Void = {}
    /// PICK-EGO collaboration: what the person did with the layer (`WebControl.onPersonDid`).
    package var did: (PickPersonDid) -> Void = { _ in }

    package private(set) var front: (pid: ProcessID, bundle: String?)?
    private var pickableFront: ProcessID?

    private enum Phase: Equatable { case closed, opening, open }
    private var phase = Phase.closed
    /// Bumped whenever a session starts or ends: a late answer from the AX thread for an older one is dropped.
    private var ticket = 0
    private var sessionPid: ProcessID?
    package private(set) var snapshot: PickSnapshot?
    package private(set) var selected: Int?
    private var lastCenter: CGPoint?
    package private(set) var inMenu = false
    /// The window selection to come back to when the menu closes.
    private var saved: (identity: Int?, center: CGPoint?)?
    private var scrolled = ScrollRatchet(), edge: (dx: Double, dy: Double)?, reading = false
    private struct Burst { var count = 0, dx = 0.0, dy = 0.0, rects: [PickRect], identity: Int? }
    private var burst: Burst?

    package var isOpen: Bool { phase != .closed }
    /// The selected element's name (nil: none, or unnamed).
    private var selectedLabel: String? {
        guard let selected, let snapshot, snapshot.elements.indices.contains(selected) else { return nil }
        let label = snapshot.elements[selected].label
        return label.isEmpty ? nil : label
    }
    package var surface: WebLayer.Surface { inMenu ? .menu : .app }
    private var identity: Int? { selected.flatMap { i in snapshot.flatMap { $0.identities.indices.contains(i) ? $0.identities[i] : nil } } }

    // MARK: what is in front

    /// Cached for the input thread: an AX window there to read (checked when the app came to the front and when its
    /// windows change). DS Control itself and the browsers are never picked here.
    package func isPickable(_ pid: ProcessID) -> Bool { pickableFront == pid }

    package func frontChanged(pid: ProcessID?, bundle: String?) {
        front = pid.map { ($0, bundle) }
        pickableFront = nil
        if isOpen, sessionPid != pid { closeQuietly() }
        guard let pid, pid != ownPid, !isBrowser(bundle) else { source?.watchFront(nil); return }
        source?.watchFront(pid)
        check(pid)
    }

    private func check(_ pid: ProcessID) {
        source?.checkPickable(pid) { [weak self] ok in
            self?.onMain { guard let self, self.front?.pid == pid else { return }; self.pickableFront = ok ? pid : nil }
        }
    }

    private func hook() {
        source?.onFrontChanged = { [weak self] pid in self?.onMain { if self?.front?.pid == pid { self?.check(pid) } } }
        source?.onRefresh = { [weak self] snapshot in self?.onMain { self?.refreshed(snapshot) } }
    }

    // MARK: commands

    package func perform(_ commands: [WebLayer.Command]) {
        // A click, or Esc out of the window, ends it by itself: no close cue over its own.
        let activates = commands.contains(.activate(newTab: false))
        let finished = activates || (commands.contains(.escape) && !inMenu)
        for command in commands {
            switch command {
            case .open: open()
            case .close: close(cue: !finished, escapeMenu: !activates)
            case .move(let direction): move(direction)
            case .activate: activate()
            case .menu: menu()
            case .escape: escapeKey()
            case .scroll(let dx, let dy): scrollBy(dx, dy)
            case .tab, .back: break   // the browser's
            }
        }
    }

    private func open() {
        end()
        guard let front, let source else { play(.deny, 0); drop(); return }
        ticket += 1
        let ticket = ticket, started = AppEngine.clock.wallNow
        phase = .opening; sessionPid = front.pid
        source.open(pid: front.pid, bundle: front.bundle, screens: screens()) { [weak self] snapshot in
            self?.onMain {
                guard let self, self.ticket == ticket, self.phase == .opening else { return }
                guard let snapshot, !snapshot.elements.isEmpty else {
                    self.log(L10n.t("pick.log.nothingToPick.status", ["app": front.bundle ?? "?"])); self.play(.deny, 0)
                    self.end(); self.drop(); return
                }
                self.phase = .open
                let s = snapshot.stats, total = Int(AppEngine.clock.wallNow.timeIntervalSince(started) * 1000)
                let yesNo = { (on: Bool) in L10n.t(on ? "pick.log.yes.label" : "pick.log.no.label") }
                self.log(L10n.t("pick.log.opened.status", [
                    "app": front.bundle ?? "?", "elements": snapshot.elements.count, "nodes": s.nodes, "ms": s.milliseconds, "total": total,
                    "timedOut": yesNo(s.timedOut), "capped": yesNo(s.capped),
                    "switched": L10n.t(s.switched ? "pick.log.switchSet.label" : "pick.log.switchUnset.label"),
                    "retried": s.retried ? L10n.t("pick.log.readAgain.label") : "",
                ]))
                self.snapshot = snapshot
                self.select(PickRules.pickInitial(snapshot.rects, viewport: PickRect(snapshot.window), focused: snapshot.focused))
                self.show()
                self.play(.open, self.pan(self.selected))
            }
        }
    }

    private func move(_ direction: WebLayer.Direction) {
        guard phase == .open, let snapshot, let current = selected else { return }
        guard let next = PickRules.pickNext(snapshot.rects, current: current, direction: PickRules.Direction(rawValue: direction.rawValue)!) else {
            play(.wall, ["left": -0.8, "right": 0.8][direction.rawValue] ?? 0); return
        }
        select(next); show()
        play(.select, pan(next))
    }

    private func activate() {
        guard phase == .open, let identity else { return }
        let pan = pan(selected), label = selectedLabel
        source?.activate(identity) { [weak self] outcome in
            self?.onMain {
                guard let self else { return }
                if outcome.gone { self.play(.deny, 0); return }
                self.did(PickPersonDid(kind: outcome.done == .focused ? "focus" : "press", label: label))
                self.answer(outcome.done == .focused ? .focus : .activate, pan: pan, fallback: outcome.fallback)
            }
        }
    }

    /// □: the element's context menu; its items become what is picked. No menu within the wait: deny, and the
    /// selection stays on the window.
    private func menu() {
        guard phase == .open, let identity else { return }
        if inMenu { play(.deny, 0); return }
        did(PickPersonDid(kind: "menu", label: selectedLabel))
        let ticket = ticket, back = (identity: Optional(identity), center: lastCenter)
        source?.showMenu(identity) { [weak self] outcome, menu in
            self?.onMain {
                guard let self, self.ticket == ticket, self.phase == .open, !self.inMenu else { return }
                guard let menu, !menu.elements.isEmpty else {
                    if menu != nil { self.source?.leaveMenu { _ in }; self.escape() }   // a menu with nothing to pick
                    self.log(L10n.t("pick.log.menuMissing.status")); self.play(.deny, 0); return
                }
                self.saved = back; self.inMenu = true
                self.snapshot = menu
                self.select(0); self.show()
                self.answer(.menu, pan: self.pan(0), fallback: outcome.fallback)
            }
        }
    }

    /// △ (and ○ in a menu): Esc to the app. In a menu that closes the menu and the window's selection comes back.
    private func escapeKey() {
        guard phase == .open else { return }
        escape()
        if inMenu { leaveMenu(); play(.close, 0) } else { play(.activate, pan(selected)) }
    }

    private func leaveMenu() {
        inMenu = false
        let back = saved, ticket = ticket
        saved = nil
        lastCenter = back?.center
        source?.leaveMenu { [weak self] window in
            self?.onMain {
                guard let self, self.ticket == ticket, self.phase == .open, !self.inMenu else { return }
                guard let window, !window.elements.isEmpty else { self.closeQuietly(); return }
                self.apply(window, keep: back?.identity, cue: false)
            }
        }
    }

    private func scrollBy(_ dx: Double, _ dy: Double) {
        guard phase == .open, let snapshot else { return }
        let point = selected.map { snapshot.rects[$0].center } ?? CGPoint(x: snapshot.window.midX, y: snapshot.window.midY)
        did(PickPersonDid(kind: "scroll", label: nil))
        scroll(dx, dy, point)
        // Pushing on at the edge where it stopped: nothing moves, so no detents.
        if let edge, (dy != 0 && dy.sign == edge.dy.sign && edge.dy != 0) || (dx != 0 && dx.sign == edge.dx.sign && edge.dx != 0) {} else {
            if let delay = scrolled.moved(abs(dx) + abs(dy)) {
                let side = pan(selected)
                ScrollRatchet.play(after: delay) { [weak self] in self?.play(.ratchet, side) }
            }
        }
        if burst == nil { burst = Burst(rects: snapshot.rects, identity: identity) }
        burst!.count += 1; burst!.dx += dx; burst!.dy += dy
        let count = burst!.count, ticket = ticket
        // The highlight follows the content while it scrolls: one read at a time.
        if !reading {
            reading = true
            source?.refresh(screens: nil) { [weak self] snapshot in
                self?.onMain {
                    guard let self else { return }
                    self.reading = false
                    guard self.ticket == ticket, self.phase == .open, let snapshot, snapshot.menu == self.inMenu, !snapshot.elements.isEmpty else { return }
                    self.apply(snapshot, keep: self.identity, cue: false)
                }
            }
        }
        after(timing.scrollSettle) { [weak self] in
            guard let self, self.ticket == ticket, self.burst?.count == count else { return }
            self.settle()
        }
    }

    /// Supervisor change 4: the burst is over. Read once more (scrolled content often posts nothing), then: the
    /// scroll bar at its end in the direction scrolled, or — with no scroll bar to ask — nothing moved at all: the edge.
    private func settle() {
        guard let burst else { return }
        self.burst = nil
        let ticket = ticket
        source?.refresh(screens: nil) { [weak self] snapshot in
            self?.onMain {
                guard let self, self.ticket == ticket, self.phase == .open, let snapshot, snapshot.menu == self.inMenu else { return }
                if !snapshot.elements.isEmpty { self.apply(snapshot, keep: self.identity, cue: true) }
                guard let ask = snapshot.identities.contains(where: { $0 == burst.identity }) ? burst.identity : self.identity else {
                    self.edge(snapshot.rects == burst.rects, burst); return
                }
                self.source?.scrollPosition(ask) { [weak self] position in
                    self?.onMain {
                        guard let self, self.ticket == ticket else { return }
                        self.edge(Self.atEnd(position, dx: burst.dx, dy: burst.dy) ?? (snapshot.rects == burst.rects), burst)
                    }
                }
            }
        }
    }

    private func edge(_ atEdge: Bool, _ burst: Burst) {
        guard atEdge else { edge = nil; return }
        if edge == nil { play(.edge, pan(selected)) }
        edge = (burst.dx, burst.dy)
    }

    /// The scroll bar of the axis scrolled most, at its end that way; nil when that axis has no bar.
    package static func atEnd(_ position: PickScroll?, dx: Double, dy: Double) -> Bool? {
        let vertical = abs(dy) >= abs(dx)
        guard let value = vertical ? position?.vertical : position?.horizontal else { return nil }
        let toward = vertical ? dy : dx
        return toward > 0 ? value >= 0.999 : value <= 0.001
    }

    private func close(cue: Bool, escapeMenu: Bool) {
        guard isOpen else { return }
        if inMenu, escapeMenu { escape() }   // leaving with a menu up: it goes too
        end()
        if cue { play(.close, 0) }
    }

    /// Ends the session here and closes the layer; nothing is sent to the app.
    package func closeQuietly() {
        guard isOpen else { return }
        end(); drop()
    }

    private func end() {
        if phase != .closed { source?.close() }
        ticket += 1
        phase = .closed; sessionPid = nil
        snapshot = nil; selected = nil; lastCenter = nil; inMenu = false; saved = nil
        burst = nil; reading = false; scrolled.reset(); edge = nil
        overlay?.hide()
    }

    // MARK: refreshes

    /// The app changed by itself (debounced notifications).
    private func refreshed(_ snapshot: PickSnapshot) {
        guard phase == .open, snapshot.pid == sessionPid, snapshot.menu == inMenu else { return }
        if snapshot.elements.isEmpty {
            // The menu went away by itself (a click elsewhere), or the window closed.
            if inMenu { leaveMenu() } else { log(L10n.t("pick.log.windowEmpty.status")); play(.close, 0); closeQuietly() }
            return
        }
        apply(snapshot, keep: identity, cue: true)
    }

    /// A new read: the selection stays on the same AX object if it is still there and in view; otherwise it snaps
    /// to what is nearest where it was (with the snap cue, as on the page).
    private func apply(_ new: PickSnapshot, keep identity: Int?, cue: Bool) {
        let current = identity.flatMap { new.identities.firstIndex(of: $0) }
        let (index, snapped) = PickRules.snap(new.rects, current: current, viewport: PickRect(new.window), lastCenter: lastCenter)
        snapshot = new
        select(index ?? PickRules.pickInitial(new.rects, viewport: PickRect(new.window), focused: new.focused))
        show()
        if cue, snapped { play(.snap, pan(selected)) }
    }

    // MARK: -

    private func select(_ index: Int?) {
        selected = index
        if let index, let snapshot, snapshot.rects.indices.contains(index) { lastCenter = snapshot.rects[index].center }
    }

    private func show() {
        guard let snapshot else { return }
        overlay?.show(snapshot.rects, selected: selected, color: highlight(), bar: bar(snapshot))
    }

    /// The hint bar's words, as the page's: the roles (drawn as whatever key does each now) and what they do here, then
    /// the selected element's name.
    package func bar(_ snapshot: PickSnapshot) -> PickBar {
        let hints: [PickBar.Hint] = inMenu
            ? [.init(role: .confirm, word: L10n.t("app.pick.choose.action")), .init(role: .back, word: L10n.t("app.pick.closeMenu.action"))]
            : [.init(role: .confirm, word: L10n.t("app.pick.open.action")), .init(role: .menu, word: L10n.t("app.pick.menu.action")),
               .init(role: .escape, word: L10n.t("app.pick.escape.action")), .init(role: .back, word: L10n.t("app.pick.exit.action"))]
        let label = selected.flatMap { snapshot.elements.indices.contains($0) ? snapshot.elements[$0].label : nil } ?? ""
        return PickBar(title: L10n.t("app.pick.bar.title"), hints: hints, label: label, labelTitle: L10n.t("app.pick.selected.label"), anchor: snapshot.window,
                       outside: inMenu, swapConfirm: swapConfirm())
    }

    /// -1 (left edge) … +1 (right edge) of the screen the element is on.
    private func pan(_ index: Int?) -> Double {
        guard let index, let snapshot, snapshot.rects.indices.contains(index) else { return 0 }
        let center = snapshot.rects[index].center
        let all = screens()
        guard let screen = all.first(where: { $0.contains(center) }) ?? all.first, screen.width > 0 else { return 0 }
        return max(-1, min(1, (center.x - screen.minX) / screen.width * 2 - 1))
    }

    private func answer(_ cue: WebCue, pan: Double, fallback: Bool) {
        guard fallback else { play(cue, pan); return }
        play(.fallback, pan)
        after(timing.fallbackLead) { [weak self] in self?.play(cue, pan) }
    }
}
