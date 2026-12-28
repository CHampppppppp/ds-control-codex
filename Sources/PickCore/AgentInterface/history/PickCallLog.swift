// PICK-EGO history (refactor-design §二): one structured record per Agent call, refusals included. The reply builder
// and the call log read the same record; nothing about an outcome is only in prose.
import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL

package struct PickCallRecord: Equatable {
    package enum Call: String, Equatable { case act, scroll, run, input }
    /// Who acted: the Agent (a `dsctl pick` call) or the person (through DS Control's own pick layer).
    package enum Actor: String, Equatable { case agent, person }
    package var at: Date
    package var call: Call
    /// What the call named: element ids for act, the direction for scroll, step count for run; the element's name (or
    /// the kind) for the person.
    package var asked: String
    /// `acted`, `scrolled`, `ran`, or the refusal code; for the person, what they did (`press`, `menu`, `scroll`, …).
    package var result: String
    package var tier: AgentTier?
    /// The refusal reason or the run's failing step, as said to the Agent.
    package var reason: String?
    package var actor: Actor = .agent
    /// The person's record: the element's name and the app it happened in, and how many times in a row.
    package var label: String?
    package var target: String?
    package var times = 1
    /// The person's record was in a reply to the Agent already.
    package var told = false
}

extension AgentPickService {
    package static let callLogLimit = 200

    /// Wraps a call's reply so its outcome is recorded once, whatever path answered it.
    package func recording(_ call: PickCallRecord.Call, asked: String, _ done: @escaping (CLIPickOutcome) -> Void)
        -> (CLIPickOutcome) -> Void {
        let started = now()
        // Unattended without the controller: the reply says so, once per control session (state/PickControllerAway).
        let said = { [self] (outcome: CLIPickOutcome) in noting(takeControllerAwayNote(), done)(outcome) }
        return { [self] outcome in
            record(PickCallRecord(at: started, call: call, asked: asked, result: Self.resultCode(outcome),
                                  tier: Self.resultTier(outcome), reason: Self.resultReason(outcome)))
            said(outcome)
        }
    }

    package func record(_ entry: PickCallRecord) {
        callLog.append(entry)
        if callLog.count > Self.callLogLimit { callLog.removeFirst(callLog.count - Self.callLogLimit) }
    }

    package static func resultCode(_ outcome: CLIPickOutcome) -> String {
        switch outcome {
        case .acted: return "acted"
        case .scrolled: return "scrolled"
        case .sent(_, let input, let sent, _): return sent < max(1, input.combos.count) ? "sent-stopped" : "sent"
        case .scrolledInterrupted(let report): return report.stopCode.map { "scrolled-stopped:\($0)" } ?? "scrolled-unread"
        case .ran(let report): return report.failure?.code ?? "ran"
        case .refused(let code, _, _, _): return code
        }
    }

    package static func resultTier(_ outcome: CLIPickOutcome) -> AgentTier? {
        switch outcome {
        case .acted(let tier, _, _, _, _, _, _, _), .scrolled(let tier, _, _, _, _, _, _), .sent(let tier, _, _, _): return tier
        case .scrolledInterrupted(let report): return report.tier
        case .ran, .refused: return nil
        }
    }

    package static func resultReason(_ outcome: CLIPickOutcome) -> String? {
        switch outcome {
        case .refused(_, let reason, _, _): return reason
        case .ran(let report): return report.failure.map { "\($0.step): \($0.reason)" }
        case .scrolledInterrupted(let report): return report.stoppedBy ?? report.readBackFailure
        case .sent(_, _, _, let delta): return delta?.readBackFailure
        case .acted, .scrolled: return nil
        }
    }
}
