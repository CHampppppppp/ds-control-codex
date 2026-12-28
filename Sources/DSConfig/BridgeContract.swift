// XP-117 (design.md §6): the page bridge as both systems' hosts speak it. The tables come from contracts/bridge.json
// (BridgeContract+Generated.swift, scripts/gen-bridge.mjs); this file holds what is computed from them: the answer
// to the page's first request, `hello`.
import Foundation

package enum BridgeContract {
    package struct Request: Equatable, Sendable {
        package let domain: String
        package let required: Set<String>
        package let optional: Set<String>
        package init(domain: String, required: Set<String>, optional: Set<String>) {
            self.domain = domain; self.required = required; self.optional = optional
        }
    }

    /// The answer to `hello` (design.md §6.2). `keys.system` and `keys.fn` come from the key table; the host reports
    /// the rest (`reported`), and a capability it does not report is false. `variant` is read by the page's
    /// dictionary and key catalog only.
    package static func hello(system: KeyCatalog.System = .current, reported: [String: Bool]) -> [String: Any] {
        var flags: [String: Bool] = [:]
        for name in capabilities { flags[name] = reported[name] ?? false }
        flags["keys.system"] = has(.system, on: system)
        flags["keys.fn"] = has(.fn, on: system)
        return [
            "contract": contract,
            "capabilities": flags,
            "variant": system.rawValue,
            "keys": ["layout": layouts[system] ?? "", "labels": labels(on: system)],
            "assetBase": assetBase,
        ]
    }

    /// Each modifier key this system has, by key name, and what its cap reads (`PrimaryLeft`: ⌘ on macOS, Ctrl on Windows).
    package static func labels(on system: KeyCatalog.System) -> [String: String] {
        var labels: [String: String] = [:]
        for row in KeyCatalog.rows {
            guard let role = row.modifier, (system == .mac ? row.mac : row.win) != nil, let label = keyLabels[system]?[role] else { continue }
            labels[row.name] = label
        }
        return labels
    }

    private static func has(_ role: KeyCatalog.Role, on system: KeyCatalog.System) -> Bool {
        KeyCatalog.rows.contains { $0.modifier == role && (system == .mac ? $0.mac : $0.win) != nil }
    }
}
