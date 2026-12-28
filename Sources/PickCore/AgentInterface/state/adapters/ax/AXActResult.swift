// PICK-EGO (spec 03 "后端适配器"): an AX adapter outcome → the reply. Every fallback and every "did nothing" reason
// is said in human words through the locale dictionaries; an obscured or off-screen target is a clear refusal (D1).
import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL

extension AgentPickService {
    /// `gone`: the STALE_ELEMENT key for this action. `rejected`: the refusal when the adapter did nothing.
    package func axActResult(_ outcome: PickOutcome, entry: TargetEntry, snapshot: LoadedSnapshot, textEntry: Bool,
                     goneKey: String, rejected: CLIPickListError) -> Result<ActionExecInfo, CLIPickListError> {
        if outcome.gone { return .failure(CLIPickListError(code: "STALE_ELEMENT", reason: Self.cliMsg(goneKey))) }
        if let refusal = Self.axRefusal(outcome, entry: entry.cli) { return .failure(refusal) }
        if outcome.done == .none {
            guard let why = outcome.noneReason.map(Self.axWhy) else { return .failure(rejected) }
            return .failure(CLIPickListError(code: rejected.code, reason: Self.cliMsg("cli.pick.err.because.error",
                                                                                       ["error": rejected.reason, "why": why])))
        }
        if outcome.fallback { emitWebCue(.fallback, panForEntry(entry, in: snapshot)) }
        return .success(ActionExecInfo(fallback: outcome.fallback, fallbackReason: outcome.fallbackReason,
                                       focused: textEntry || outcome.done == .focused,
                                       fillStatus: outcome.fillStatus, valuePreview: outcome.valuePreview,
                                       notes: outcome.fallbacks.map(Self.axFallbackNote)))
    }

    /// D1: the hit test before a fallback click found something on top, or the centre off every screen.
    package static func axRefusal(_ outcome: PickOutcome, entry el: CLIPickElement) -> CLIPickListError? {
        var values: [String: Any] = ["id": el.id, "kind": el.kind, "label": AgentPickService.labelOrUnnamed(el.label)]
        switch outcome.noneReason {
        case .obscured?:
            values["by"] = outcome.obscuredBy ?? cliMsg("cli.pick.obscuredByUnknown.label")
            return CLIPickListError(code: "OBSCURED", reason: cliMsg("cli.pick.err.obscured.error", values))
        case .offscreen?:
            return CLIPickListError(code: "OFFSCREEN", reason: cliMsg("cli.pick.err.offscreen.error", values))
        default:
            return nil
        }
    }

    /// Before an action: the probe says the element is gone, disabled or out of sight. nil: live, or read again.
    package static func axProbeRefusal(_ probe: PickProbe, entry el: CLIPickElement) -> CLIPickListError? {
        let values: [String: Any] = ["id": el.id, "kind": el.kind, "label": AgentPickService.labelOrUnnamed(el.label)]
        switch probe {
        case .gone: return CLIPickListError(code: "STALE_ELEMENT", reason: cliMsg("cli.pick.err.elementGoneBeforeAct.error"))
        case .disabled: return CLIPickListError(code: "DISABLED", reason: cliMsg("cli.pick.err.disabled.error", values))
        case .outOfSight: return CLIPickListError(code: "OFFSCREEN", reason: cliMsg("cli.pick.err.offscreen.error", values))
        case .live, .unknownIdentity, .windowChanged: return nil
        }
    }

    package static func axFallbackNote(_ fallback: PickFallback) -> String {
        let how: String
        switch fallback.code {
        case .clickToFocus: how = cliMsg("cli.pick.act.how.clickToFocus.status")
        case .clickToPress: how = cliMsg("cli.pick.act.how.clickToPress.status")
        case .rightClickForMenu: how = cliMsg("cli.pick.act.how.rightClickForMenu.status")
        case .typedInsteadOfValue: how = cliMsg("cli.pick.act.how.typedInsteadOfValue.status")
        }
        return cliMsg("cli.pick.act.fallback.status", ["how": how, "why": axWhy(fallback.reason)])
    }

    package static func axWhy(_ reason: PickFallback.Reason) -> String {
        switch reason {
        case .focusNotSettable: return cliMsg("cli.pick.act.why.focusNotSettable.status")
        case .pressMissing: return cliMsg("cli.pick.act.why.pressMissing.status")
        case .pressFailed: return cliMsg("cli.pick.act.why.pressFailed.status")
        case .showMenuMissing: return cliMsg("cli.pick.act.why.showMenuMissing.status")
        case .showMenuFailed: return cliMsg("cli.pick.act.why.showMenuFailed.status")
        case .valueNotSettable: return cliMsg("cli.pick.act.why.valueNotSettable.status")
        case .valueWriteRefused: return cliMsg("cli.pick.act.why.valueWriteRefused.status")
        case .valueWriteIgnored: return cliMsg("cli.pick.act.why.valueWriteIgnored.status")
        }
    }

    package static func axWhy(_ reason: PickOutcome.NoneReason) -> String {
        switch reason {
        case .notAnInput: return cliMsg("cli.pick.act.why.notAnInput.status")
        case .stepFailed: return cliMsg("cli.pick.act.why.stepFailed.status")
        case .webContentMenu: return cliMsg("cli.pick.act.why.webContentMenu.status")
        case .showMenuMissing: return cliMsg("cli.pick.act.why.showMenuMissing.status")
        case .showMenuFailed: return cliMsg("cli.pick.act.why.showMenuFailed.status")
        case .menuNotSeen: return cliMsg("cli.pick.act.why.menuNotSeen.status")
        case .obscured, .offscreen: return cliMsg("cli.pick.act.why.covered.status")
        }
    }
}
