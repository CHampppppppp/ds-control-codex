// PICK-EGO collaboration: releasing a held action. Right before an element action or a scroll is performed it passes
// `releaseWhenStill` (PickHold). When it had to wait, the target is checked once more, the same probe as before the
// announcement (the page's status and the element's id resolved live; an app element's AX probe): the person may have
// changed things meanwhile. Gone, moved or changed: refused `CHANGED_BY_PERSON` (the reply then says what the person
// changed), nothing performed. The person still working at the deadline: `PERSON_BUSY`, nothing performed.
import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL

extension AgentPickService {
    /// An element action of the current session: `perform` runs once the person is still and the element still is
    /// what was announced. Otherwise the session ends with the refusal.
    package func releaseElementAction(_ session: ActiveSession, entry: TargetEntry, _ act: @escaping () -> Void) {
        // GO-5: in a `go` run the line's own feel plays as it is performed.
        let perform = { [self] in
            goPerforming(pan: panForEntry(entry, in: session.snapshot))
            act()
        }
        releaseWhenStill(session: session.token) { [self] end in
            if case .released = end, let away = controllerStillAllows(controllerVerdict(session.snapshot)) {
                refuseHeld(session, away, element: entry.cli)
                return
            }
            switch end {
            case .released(held: false): perform()
            case .released(held: true):
                recheckAfterHold(session.snapshot, entry: entry) { [self] changed in
                    guard active?.token == session.token else { return }
                    if let changed { refuseHeld(session, changed, element: entry.cli) } else { perform() }
                }
            case .busy: refuseHeld(session, Self.personBusy(), element: entry.cli)
            }
        }
    }

    /// A scroll of the current session (its first page, or a later one: `refuse` answers for the pages already done).
    /// `area`: the scroll area (`--in`), checked again like an element after a hold.
    package func releaseScroll(token: Int, snapshot: LoadedSnapshot, area: TargetEntry? = nil, refuse: @escaping (CLIPickListError) -> Void,
                       _ perform: @escaping () -> Void) {
        releaseWhenStill(session: token) { [self] end in
            if case .released = end, let away = controllerStillAllows(controllerVerdict(snapshot)) { refuse(away); return }
            switch end {
            case .released(held: false): perform()
            case .released(held: true):
                recheckAfterHold(snapshot, entry: area) { [self] changed in
                    guard active?.token == token else { return }
                    if let changed { cue(.handBack, 0); refuse(changed) } else { perform() }
                }
            case .busy: refuse(Self.personBusy())
            }
        }
    }

    private func refuseHeld(_ session: ActiveSession, _ err: CLIPickListError, element: CLIPickElement) {
        if err.code == "CHANGED_BY_PERSON" { cue(.handBack, 0) }
        recordDiagnostic(snapshot: session.snapshot, tier: session.tier ?? .direct, action: "held", element: element, outcome: err.code)
        finishActive(.refused(code: err.code, reason: err.reason, otherElement: nil))
    }

    /// After a hold: the front app, then (web) the page and the element by id, or (app) the element's probe. Answers
    /// nil when all is as announced, or the refusal naming what changed.
    package func recheckAfterHold(_ snapshot: LoadedSnapshot, entry: TargetEntry?, _ done: @escaping (CLIPickListError?) -> Void) {
        guard let front = frontmost(), front.pid == snapshot.pid else {
            let app = frontmost().map(displayName) ?? Self.cliMsg("cli.pick.appUnnamed.label")
            done(Self.changedByPerson(Self.cliMsg("cli.pick.changed.app.label", ["app": app])))
            return
        }
        if snapshot.source == "web" { recheckPage(snapshot, entry: entry, done); return }
        guard let entry else { done(nil); return }
        guard let ax = axSource, let identity = entry.axIdentity else {
            done(Self.changedByPerson(Self.cliMsg("cli.pick.changed.gone.label")))
            return
        }
        ax.probeResult(identity) { [self] probe in
            onMain { done(Self.heldProbe(probe, was: entry.rect)) }
        }
    }

    /// An app element's probe after a hold, as the refusal it calls for (nil: live where it was).
    package static func heldProbe(_ probe: PickProbe, was rect: PickRect) -> CLIPickListError? {
        switch probe {
        case .live(let now): return moved(rect, now) ? changedByPerson(cliMsg("cli.pick.changed.moved.label")) : nil
        case .disabled: return changedByPerson(cliMsg("cli.pick.changed.disabled.label"))
        case .windowChanged: return changedByPerson(cliMsg("cli.pick.changed.page.label"))
        case .gone, .outOfSight, .unknownIdentity: return changedByPerson(cliMsg("cli.pick.changed.gone.label"))
        }
    }

    /// The part of a page rect inside the viewport (the rect itself when it is not inside at all).
    package static func visiblePart(_ r: PickRect, viewport: CGSize) -> PickRect {
        let cut = CGRect(x: r.left, y: r.top, width: r.width, height: r.height).intersection(CGRect(origin: .zero, size: viewport))
        guard !cut.isNull, cut.width > 0, cut.height > 0 else { return r }
        return PickRect(left: cut.minX, top: cut.minY, width: cut.width, height: cut.height)
    }

    /// Moved by more than a few points: the highlight the person saw is no longer on it.
    package static func moved(_ a: PickRect, _ b: PickRect) -> Bool {
        abs(a.left - b.left) > 4 || abs(a.top - b.top) > 4 || abs(a.width - b.width) > 4 || abs(a.height - b.height) > 4
    }

    /// Web: the tab still shows the page that was read, and the element is still there where it was.
    private func recheckPage(_ snapshot: LoadedSnapshot, entry: TargetEntry?, _ done: @escaping (CLIPickListError?) -> Void) {
        guard let page = webPage(for: snapshot) else { done(Self.webDisconnected(snapshot.appName)); return }
        page.read("page.status", fallbackKey: "cli.pick.err.tabReadFailed.error") { [self] reply in
            onMain { [self] in
                switch reply {
                case .failure(let err): done(err)
                case .success(let status) where (status["url"] as? String) != snapshot.pageURL:
                    done(Self.changedByPerson(Self.cliMsg("cli.pick.changed.page.label")))
                case .success:
                    guard let entry else { done(nil); return }
                    recheckElement(page, entry: entry, viewport: snapshot.window.size, done)
                }
            }
        }
    }

    private func recheckElement(_ page: PickWebPage, entry: TargetEntry, viewport: CGSize, _ done: @escaping (CLIPickListError?) -> Void) {
        page.resolve(entry.cli.id) { [self] reply in
            onMain {
                switch reply {
                case .failure(let err): done(err)
                case .success(let item):
                    guard let item, let now = Self.webEntry(item, viewport: viewport) else {
                        done(Self.changedByPerson(Self.cliMsg("cli.pick.changed.gone.label")))
                        return
                    }
                    // Compared where the person can see it: a scroll area is listed by its visible part.
                    let seen = { (r: PickRect) in Self.visiblePart(r, viewport: viewport) }
                    done(Self.moved(seen(entry.rect), seen(now.rect)) ? Self.changedByPerson(Self.cliMsg("cli.pick.changed.moved.label")) : nil)
                }
            }
        }
    }
}
