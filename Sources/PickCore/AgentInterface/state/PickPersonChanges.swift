// PICK-EGO collaboration ("same page"): what the person does reaches the Agent. Their mouse and keyboard are counted
// (which app was in front, how many events; never what was typed); what they do through DS Control's own path (pad
// pick, Vimium) goes into the call history with actor = person. On the Agent's next call, when the person did
// anything, the screen is read once and compared with the Agent's last snapshot; the read becomes the Agent's snapshot,
// keeping its ids (PickIdCarry). Nothing is read when the person did nothing.
import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL

/// The person's activity since the Agent's last call.
package struct PickPersonLog {
    /// The person's last mouse, keyboard or controller input (drives the hold, PickHold).
    package var lastInput: Date?
    /// Mouse and keyboard events per front app, in the order the apps were first seen.
    package var inputs: [(app: String, count: Int)] = []
    /// When the Agent last asked (`pickPersonChanges`); nil before its first call.
    package var since: Date?
    /// The front app when the Agent last asked.
    package var frontAtCall: String?

    package var isEmpty: Bool { inputs.isEmpty }

    package mutating func count(in app: String) {
        if let i = inputs.firstIndex(where: { $0.app == app }) { inputs[i].count += 1 } else { inputs.append((app, 1)) }
    }
}

/// One action the person took through DS Control (the controller's pick layer, in a page or an app).
package struct PickPersonDid: Equatable {
    /// `press`, `focus`, `menu`, `scroll`, `back`, `tab`.
    package var kind: String
    package var label: String?
    package init(kind: String, label: String? = nil) { self.kind = kind; self.label = label }
}

extension AgentPickService {
    /// The person used the mouse or keyboard (the live input monitors; the controller's pointer and keys arrive here
    /// too, as the events DS Control posts for them): an Agent action waits, and the event is counted.
    package func personInput() {
        person.lastInput = now()
        person.count(in: lastObservedFront.map(displayName) ?? Self.cliMsg("cli.pick.appUnnamed.label"))
    }

    /// The person used the controller's pick layer (moving the selection included): an Agent action waits.
    package func personUsedController() {
        person.lastInput = now()
    }

    /// The person acted through DS Control's own path: an Agent action waits, and it is recorded with actor = person.
    /// The same action repeated within a moment (a scroll burst) is one record with a count.
    package func personDid(_ did: PickPersonDid) {
        personUsedController()
        let target = lastObservedFront.map(displayName)
        if let last = callLog.last, last.actor == .person, !last.told, last.result == did.kind, last.label == did.label,
           last.target == target, now().timeIntervalSince(last.at) < 2 {
            callLog[callLog.count - 1].times += 1
            callLog[callLog.count - 1].at = now()
            return
        }
        record(PickCallRecord(at: now(), call: did.kind == "scroll" ? .scroll : .act, asked: did.label ?? did.kind,
                              result: did.kind, actor: .person, label: did.label, target: target))
        log(L10n.t("pick.log.personDid.status", ["kind": did.kind, "label": did.label ?? "", "app": target ?? ""]))
    }

    /// The person's actions the Agent has not been told of, as the reply lists them; from now on they are told.
    package func takePersonActions() -> [CLIPickPersonAction] {
        var out: [CLIPickPersonAction] = []
        for i in callLog.indices where callLog[i].actor == .person && !callLog[i].told {
            callLog[i].told = true
            out.append(CLIPickPersonAction(kind: callLog[i].result, label: callLog[i].label, target: callLog[i].target, count: callLog[i].times))
        }
        return out
    }

    /// `CLIPickService`: what the person changed since the Agent's last call (nil: nothing, and nothing is read).
    package func pickPersonChanges(_ done: @escaping (CLIPickPersonChanges?) -> Void) {
        onMain { [self] in
            let actions = takePersonActions()
            let frontNow = lastObservedFront.map(displayName)
            var changes = CLIPickPersonChanges(
                actions: Array(actions.suffix(PickRegistry.maxPersonActions)), actionsTotal: actions.count,
                inputCount: person.inputs.reduce(0) { $0 + $1.count }, inputApps: person.inputs.map(\.app),
                frontBefore: person.frontAtCall, frontAfter: frontNow)
            // The Agent's first call has no "since": what came before is not news to it.
            let nothing = person.since == nil || (actions.isEmpty && person.isEmpty)
            person.since = now()
            person.inputs = []
            person.frontAtCall = frontNow
            guard !nothing else { done(nil); return }
            readForPerson { delta, failure in
                changes.delta = delta
                changes.readFailure = failure
                done(changes)
            }
        }
    }

    /// One read of what the Agent would read now, compared with its last snapshot (which the read replaces).
    private func readForPerson(_ done: @escaping (CLIPickDelta?, String?) -> Void) {
        guard let before = cached else { done(nil, nil); return }
        switch resolveTarget(appQuery: nil) {
        case .failure(let err): done(nil, err.reason)
        case .success(let target):
            let beforeCLI = toCLISnapshot(before)
            captureFresh(front: target.app, forceRefresh: true) { result in
                switch result {
                case .failure(let err): done(nil, err.reason)
                case .success(let after): done(CLIPickDelta.compute(before: beforeCLI, after: after), nil)
                }
            }
        }
    }
}
