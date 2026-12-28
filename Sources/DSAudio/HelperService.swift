// XP-110: the privileged helper's install state and what a self-check result does to it (BT-REPAIR), apart from the
// system calls. Moved from AudioHelper.swift (`settle`, `status`, `permission`), which keeps the macOS helper itself:
// the launch daemon, its XPC connection, the password prompt. The rules are the same on every system: a failure
// counts only when seen twice (right after an update the old files are still there for a moment), the repair prompt
// comes by itself once per launch, and a declined install is not asked for again.
import Foundation
import PAL

package enum HelperInstall: Equatable, Sendable {
    case installed, missing, installing, declined, needsRepair(HelperCheck)
}

package struct HelperService: Equatable, Sendable {
    package var service = HelperInstall.missing
    /// A failure seen once.
    package var suspect: HelperCheck?
    /// The last thing the self-check found (diagnostics and the reason the page shows).
    package var lastCheck: HelperCheck?
    /// Once per launch the password prompt comes by itself for a failed check.
    package var askedToRepair = false
    package init() {}

    /// What the caller does after `settle`.
    package enum Effect: Equatable, Sendable {
        case none
        /// A failure seen for the first time: look again after a while.
        case recheck
        /// A failure seen twice: say so (log, cue); `install`: and ask for the repair now (first time this launch).
        case broken(HelperCheck, install: Bool)
    }

    /// The files' check (`files`) and whether the helper answers, folded into the state.
    package mutating func settle(files: HelperCheck, answering: Bool) -> Effect {
        guard service != .installing else { return .none }
        let found: HelperCheck = files == .ok && !answering ? .notAnswering : files
        lastCheck = found
        switch found {
        case .ok: suspect = nil; service = .installed
        case .missing: suspect = nil; service = service == .declined ? .declined : .missing
        default:
            if suspect != found {
                suspect = found
                if case .needsRepair = service {} else if service != .declined { service = .installed }
                return .recheck
            }
            if case .needsRepair = service { service = .needsRepair(found); return .none }
            guard service != .declined else { return .none }
            service = .needsRepair(found)
            let ask = !askedToRepair
            askedToRepair = true
            return .broken(found, install: ask)
        }
        return .none
    }

    /// The install state the page reads.
    package var serviceState: String {
        switch service {
        case .installed: return "enabled"
        case .declined: return "requiresApproval"
        case .needsRepair: return "needsRepair"
        case .installing, .missing: return "notRegistered"
        }
    }

    /// The helper as a permission row: installed and answering, failing its self-check, declined, or not installed yet.
    package func permission(connected: Bool) -> String {
        switch service {
        case .installed: return connected ? "authorized" : "unknown"
        case .needsRepair: return "needsRepair"
        case .declined: return "denied"
        case .installing, .missing: return "notRequested"
        }
    }
}
