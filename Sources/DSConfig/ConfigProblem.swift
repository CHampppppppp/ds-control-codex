import Foundation

/// AC-CORE: why an operation, a plan or a commit was refused, in the four parts of design 4.3: which object, why, what
/// to do next, and the state. `code` and `rule` are stable English names for programs; `reason` and `next` are read
/// from the dictionary (`app.configTransaction.<code>.error` / `.hint`), so they follow the language.
package struct ConfigProblem: Error, Equatable, CustomStringConvertible {
    package enum Code: String, CaseIterable {
        /// The base version is not the current one.
        case stale = "STALE"
        /// The operation id was used before with different content.
        case opIdConflict = "OP_ID_CONFLICT"
        /// The operation id was used before with this content and that commit happened, but a later one replaced what
        /// it wrote: done, not to be redone (`loaded` is false).
        case replaced = "REPLACED"
        /// `--base current`: not a version the caller read, so it could overwrite a change it never saw.
        case baseNotRead = "BASE_NOT_READ"
        /// A reference names nothing that exists (`available` lists what does).
        case unknownRef = "UNKNOWN_REF"
        /// A reference that does not follow the grammar.
        case invalidRef = "INVALID_REF"
        /// An operation that is not one of the five, or misses a part.
        case invalidOp = "INVALID_OP"
        /// The operation does not apply to this kind of object.
        case unsupportedOp = "UNSUPPORTED_OP"
        case alreadyExists = "ALREADY_EXISTS"
        /// A shipped macro or the main wheel: kept, only changed.
        case builtIn = "BUILTIN_NOT_REMOVABLE"
        /// A wheel keeps its name (`system_wheel:<name>` bindings); set its `title`.
        case wheelRename = "WHEEL_RENAME"
        /// Assets are not changed through the configuration.
        case readOnly = "READ_ONLY"
        case planNotFound = "PLAN_NOT_FOUND"
        case versionNotFound = "VERSION_NOT_FOUND"
        /// The validator refused a value (its own message is the reason).
        case invalidValue = "INVALID_VALUE"
        /// Two bindings that cannot both be told apart.
        case bindingConflict = "BINDING_CONFLICT"
        /// A safety rule (`SafetyRules.all`) refused the result.
        case safetyRule = "SAFETY_RULE"
        /// Reserved for the warning rules (`WarningRules.all`); a warning never refuses a commit.
        case warning = "WARNING"

        var key: String {
            switch self {
            case .stale: "stale"; case .opIdConflict: "opIdConflict"; case .replaced: "replaced"; case .baseNotRead: "baseCurrent"; case .unknownRef: "unknownRef"; case .invalidRef: "invalidRef"
            case .invalidOp: "invalidOp"; case .unsupportedOp: "unsupportedOp"; case .alreadyExists: "alreadyExists"; case .builtIn: "builtIn"
            case .wheelRename: "wheelRename"; case .readOnly: "readOnly"; case .planNotFound: "planNotFound"; case .versionNotFound: "versionNotFound"
            case .invalidValue: "invalidValue"; case .bindingConflict: "bindingConflict"; case .safetyRule: "safetyRule"; case .warning: "warning"
            }
        }
    }

    package var code: Code
    /// The rule that decided it, e.g. `transaction.base`, `config.validate`, `bindings.conflict`, `safety.lockout`.
    package var rule: String
    package var ref: String?
    /// The field path in the configuration (`input.gestures`), when there is one.
    package var path: String?
    package var reason: String
    package var next: String
    /// For an unknown reference: the names that exist.
    package var available: [String]?
    /// In a batch: which operation (0-based) it is about.
    package var op: Int?
    /// An operation that would fix it, as JSON text (e.g. the `add profile` a slot of a missing Profile needs first).
    package var fix: String?

    package init(_ code: Code, rule: String, ref: String? = nil, path: String? = nil, reason: String? = nil, next: String? = nil,
                 available: [String]? = nil, values: [String: Any] = [:]) {
        self.code = code; self.rule = rule; self.ref = ref; self.path = path; self.available = available
        var values = values
        if let ref, values["ref"] == nil { values["ref"] = ref }
        self.reason = reason ?? L10n.of("app.configTransaction", code.key + ".error", values)
        self.next = next ?? L10n.of("app.configTransaction", code.key + ".hint", values)
    }

    package var description: String { "\(code.rawValue) \(rule)\(ref.map { " " + $0 } ?? ""): \(reason)" }

    package var json: [String: Any] {
        var o: [String: Any] = ["code": code.rawValue, "rule": rule, "reason": reason, "next": next]
        if let ref { o["ref"] = ref }
        if let path { o["path"] = path }
        if let available { o["available"] = available }
        if let op {
            o["op"] = op
            // `op` counts from 0 for programs; the sentence counts from 1, as a person does.
            o["reason"] = L10n.t("app.configTransaction.atOp.status", ["n": op + 1, "reason": reason])
        }
        if let fix, let data = fix.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: data) { o["fix"] = object }
        return o
    }

    /// The problems a validation error stands for: the validator's own message, at its field; a binding conflict once
    /// per conflict; a safety rule under its rule name.
    package static func from(_ error: Error, ref: String? = nil) -> [ConfigProblem] {
        if let problem = error as? ConfigProblem { return [problem] }
        if let problems = error as? ConfigProblems { return problems.list }
        if let rejection = error as? Bindings.Rejection {
            return rejection.conflicts.map { .init(.bindingConflict, rule: "bindings.conflict", ref: ref, path: $0.a.path, reason: $0.description) }
        }
        if let invalid = error as? Configuration.Invalid {
            if let rule = invalid.rule {
                return [.init(.safetyRule, rule: rule, ref: ref, path: invalid.field, reason: invalid.reason,
                              next: L10n.of("app.configTransaction.safety", SafetyRules.dictionaryKey(rule) + ".hint"))]
            }
            return [.init(.invalidValue, rule: "config.validate", ref: ref, path: invalid.field, reason: invalid.reason)]
        }
        return [.init(.invalidValue, rule: "config.validate", ref: ref, reason: String(describing: error))]
    }
}

/// Several problems thrown as one error.
package struct ConfigProblems: Error, CustomStringConvertible {
    package var list: [ConfigProblem]
    package init(_ list: [ConfigProblem]) { self.list = list }
    package var description: String { list.map(\.description).joined(separator: "; ") }
}
