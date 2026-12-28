import Foundation

/// CFG-CORE: the `parameters` block. Each domain registers its own entries (name, default, range, label) in its own
/// file — `Configuration+Input.swift`, `+Reminders.swift`, `+Triggers.swift` — and reads them through accessors there.
/// The list of contributing domains is `Configuration.parameterSpecs`, in the central file.
package struct ParameterSpec {
    package enum Kind {
        case number(Double, ClosedRange<Double>, choices: [Int]?)
        case toggle(Bool)
    }
    package let name: String
    package let label: String
    package let kind: Kind
    /// Only in Global: an app's Profile can't set it.
    package let globalOnly: Bool
    package static func number(_ name: String, _ label: String, _ value: Double, _ range: ClosedRange<Double>, choices: [Int]? = nil,
                       globalOnly: Bool = false) -> Self {
        .init(name: name, label: label, kind: .number(value, range, choices: choices), globalOnly: globalOnly)
    }
    package static func toggle(_ name: String, _ label: String, _ value: Bool, globalOnly: Bool = false) -> Self {
        .init(name: name, label: label, kind: .toggle(value), globalOnly: globalOnly)
    }
}

extension Configuration {
    package struct Parameters: Equatable {
        package var numbers: [String: Double] = Configuration.parameterDefaults.numbers
        package var switches: [String: Bool] = Configuration.parameterDefaults.switches
        package init() {}
        package var invertScroll: Bool { get { switches["invertScroll"]! } set { switches["invertScroll"] = newValue } }
    }
    package static let parameterDefaults: (numbers: [String: Double], switches: [String: Bool]) = {
        var numbers: [String: Double] = [:], switches: [String: Bool] = [:]
        for spec in parameterSpecs {
            switch spec.kind {
            case .number(let value, _, _): numbers[spec.name] = value
            case .toggle(let value): switches[spec.name] = value
            }
        }
        return (numbers, switches)
    }()
    package static let bounds: [String: ClosedRange<Double>] = Dictionary(uniqueKeysWithValues: parameterSpecs.compactMap {
        if case .number(_, let range, _) = $0.kind { return ($0.name, range) }
        return nil
    })
    /// Numeric parameters limited to a fixed list; the UI shows them as a picker.
    package static let choices: [String: [Int]] = Dictionary(uniqueKeysWithValues: parameterSpecs.compactMap {
        if case .number(_, _, let choices?) = $0.kind { return ($0.name, choices) }
        return nil
    })
    package static let globalOnly = Set(parameterSpecs.filter(\.globalOnly).map(\.name))
    @PerLanguage package static var parameterLabels: [String: String] = Dictionary(uniqueKeysWithValues: parameterSpecs.map { ($0.name, $0.label) })

    package static func overlayParameters(_ root: [String: JSON], into result: inout Self, app: Bool) throws {
        if let value = root["parameters"] {
            for (name, value) in try object(value, "parameters", keys: Set(bounds.keys).union(result.parameters.switches.keys).subtracting(app ? globalOnly : [])) {
                if result.parameters.switches[name] != nil {
                    guard case .bool(let b) = value else { throw Invalid("parameters." + name, L10n.t("app.config.parameters.bool.error")) }
                    result.parameters.switches[name] = b
                } else {
                    guard case .number(let raw) = value, let n = Double(raw), n.isFinite, bounds[name]!.contains(n) else { throw Invalid("parameters." + name, L10n.t("app.config.parameters.range.error", span(bounds[name]!))) }
                    result.parameters.numbers[name] = n
                }
            }
        }
        try validate(result.parameters)
    }
    package static func validate(_ p: Parameters) throws {
        for (name, list) in choices where !list.contains(where: { Double($0) == p.numbers[name]! }) {
            throw Invalid("parameters." + name, L10n.t("app.config.parameters.choice.error", ["options": list.map(String.init).joined(separator: " / ")]))
        }
        try validateInput(p)
    }
}
