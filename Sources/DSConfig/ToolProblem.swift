import Foundation

/// AC-CLI: the tool layer's own refusals, in the same four parts as `ConfigProblem` (design 4.3): `code` and `rule` are
/// stable English names; `reason` and `next` come from the dictionary (`app.tool.<key>.error` / `.hint`).
package struct ToolProblem: Error, CustomStringConvertible {
    package enum Code: String, CaseIterable {
        case usage = "USAGE"
        case unknownCommand = "UNKNOWN_COMMAND"
        case unknownType = "UNKNOWN_TYPE"
        case badInput = "BAD_INPUT"
        case appNotRunning = "APP_NOT_RUNNING"
        case appBusy = "APP_BUSY"
        case humanOnly = "HUMAN_ONLY"
        case notYetAvailable = "NOT_YET_AVAILABLE"
        case protocolError = "PROTOCOL"
        case skillNoTarget = "SKILL_NO_TARGET"
        case skillWrite = "SKILL_WRITE"
        /// Logged only: a connection from another user was closed before it could ask anything.
        case peerRefused = "PEER_REFUSED"

        package var rule: String {
            switch self {
            case .usage: "cli.usage"; case .unknownCommand: "cli.command"; case .unknownType: "cli.listType"; case .badInput: "cli.input"
            case .appNotRunning: "tool.offline"; case .appBusy: "tool.busy"; case .humanOnly: "tool.humanOnly"; case .notYetAvailable: "tool.notYet"
            case .protocolError: "tool.protocol"; case .skillNoTarget: "skill.targets"; case .skillWrite: "skill.write"; case .peerRefused: "tool.peer"
            }
        }
        var key: String {
            switch self {
            case .usage: "usage"; case .unknownCommand: "unknownCommand"; case .unknownType: "unknownType"; case .badInput: "badInput"
            case .appNotRunning: "appNotRunning"; case .appBusy: "appBusy"; case .humanOnly: "humanOnly"; case .notYetAvailable: "notYetAvailable"
            case .protocolError: "protocol"; case .skillNoTarget: "skillNoTarget"; case .skillWrite: "skillWrite"; case .peerRefused: "peerRefused"
            }
        }
    }

    package var code: Code
    package var ref: String?
    package var reason: String
    package var next: String
    package var available: [String]?

    /// `values` fill the dictionary's `{name}` slots (`detail`, `expected`, `ref` …).
    package init(_ code: Code, ref: String? = nil, available: [String]? = nil, values: [String: Any] = [:]) {
        self.code = code; self.ref = ref; self.available = available
        var values = values
        if let ref, values["ref"] == nil { values["ref"] = ref }
        reason = L10n.of("app.tool", code.key + ".error", values)
        next = L10n.of("app.tool", code.key + ".hint", values)
    }

    package var description: String { "\(code.rawValue) \(code.rule)\(ref.map { " " + $0 } ?? ""): \(reason)" }

    package var json: [String: Any] {
        var o: [String: Any] = ["code": code.rawValue, "rule": code.rule, "reason": reason, "next": next]
        if let ref { o["ref"] = ref }
        if let available { o["available"] = available }
        return o
    }
}
