import Foundation

/// AC-SAFE (design 6): 按块恢复默认. A block is a part of `config.json` the user can put back to how DS Control ships
/// (`Configuration.shippedJSON`), alone or with others; whatever no chosen block names stays exactly as it is. The
/// last three — each app's Profile, the user's own macros, what the skill wheels hold — are never chosen unless the
/// user ticks them (`defaultOn` false). The deleted cards and edit times (`local.json`) always stay.
///
/// The page, `dsctl reset <block>…` (AC-CLI) and the store all go through `Configuration.resetting(_:)`, and the result
/// is checked like any other candidate (a user macro still named by a key refuses the reset, it is never cut loose).
package enum ResetBlock: String, CaseIterable, Comparable {
    case keys, input, ownership, handoff, haptics, light, triggers, microphone, appearance, reminders, wheelSettings
    case profiles, macros, wheelContent, agent

    /// Ticked when the user opens the multi-select; the last four only when the user asks for them.
    package var defaultOn: Bool { ![.profiles, .macros, .wheelContent, .agent].contains(self) }
    package static var defaults: Set<ResetBlock> { Set(allCases.filter(\.defaultOn)) }
    package static func < (a: Self, b: Self) -> Bool { allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)! }
    /// The user's name for it (`reset.block.<id>.name`, the page's too).
    package var label: String { L10n.of("reset.block", rawValue + ".name") }

    /// `UNKNOWN_REF` with every block name when a name is not one (the CLI's `reset <block>`).
    package static func parse(_ names: [String]) throws -> Set<ResetBlock> {
        var result = Set<ResetBlock>()
        for name in names {
            guard let block = ResetBlock(rawValue: name) else {
                throw ConfigProblem(.unknownRef, rule: "reset.block", ref: "block:" + name, available: allCases.map(\.rawValue))
            }
            result.insert(block)
        }
        return result
    }

    /// What the block owns in the file: whole top-level keys, fields of a block (`input.gestures`), and parameters.
    var paths: (keys: [String], fields: [String], parameters: [String]) {
        switch self {
        case .keys: (["base", "macro", "triggers", "returnGuard", "slashText", "atText"], [], [])
        case .input: ([], ["input.gestures"], Configuration.inputParameters.map(\.name))
        case .ownership: (["handBack", "handBackRules"], ["input.desktopAtLaunch"], [])
        case .handoff: ([], ["input.edgePush"], [])
        case .haptics: (["haptics"], [], [])
        case .light: (["light"], [], [])
        case .triggers: (["triggerEffects", "triggerUses"], [], Configuration.triggerParameters.map(\.name))
        case .microphone: (["dictation"], [], [])
        case .appearance: (["appearance"], [], [])
        case .reminders: (["reminders"], [], Configuration.reminderParameters.map(\.name))
        case .wheelSettings: ([], [], [])   // see `resetting`: every wheel keeps its title and cells
        case .profiles: (["apps"], [], [])
        case .macros: ([], [], [])
        case .wheelContent: (["wheel"], [], [])   // and every wheel's cells; wheels other than the main one go
        case .agent: (["agent"], [], [])
        }
    }
}

extension Configuration {
    /// This configuration with `blocks` back to the shipped default. Throws what validation throws.
    package func resetting(_ blocks: Set<ResetBlock>) throws -> Configuration {
        var root = object(differencesOnly: true)
        let shipped = StrictRead.object(Data(Self.shippedJSON.utf8)) ?? [:]   // XP-103: numbers exact on both systems
        func put(_ key: String, _ value: Any?, in object: inout [String: Any]) { object[key] = value }
        for block in blocks.sorted() {
            let (keys, fields, parameters) = block.paths
            for key in keys { put(key, shipped[key], in: &root) }
            for field in fields {
                let parts = field.split(separator: ".").map(String.init)
                var section = root[parts[0]] as? [String: Any] ?? [:]
                put(parts[1], (shipped[parts[0]] as? [String: Any])?[parts[1]], in: &section)
                root[parts[0]] = section.isEmpty ? nil : section
            }
            if !parameters.isEmpty {
                var values = root["parameters"] as? [String: Any] ?? [:]
                let defaults = shipped["parameters"] as? [String: Any] ?? [:]
                for name in parameters { put(name, defaults[name], in: &values) }
                root["parameters"] = values.isEmpty ? nil : values
            }
            if block == .keys || block == .macros {
                // The keys own the macros they ship with (`dictation_toggle`, the sample `user:` one the
                // shipped triggers name): those come back as shipped, other non-`user:` ones go, and a `binding:` one
                // the user added stays with whatever still binds it. The macros block is the `user:` ones: back to
                // the shipped sample, the rest gone (refused while a key still names one).
                var macros = root["macros"] as? [String: Any] ?? [:]
                let shippedMacros = shipped["macros"] as? [String: Any] ?? [:]
                for id in Set(macros.keys).union(shippedMacros.keys) {
                    let user = id.hasPrefix("user:"), binding = id.hasPrefix("binding:")
                    if block == .keys, shippedMacros[id] != nil || (!user && !binding) { macros[id] = shippedMacros[id] }
                    if block == .macros, user { macros[id] = shippedMacros[id] }
                }
                root["macros"] = macros.isEmpty ? nil : macros
            }
        }
        if blocks.contains(.wheelSettings) || blocks.contains(.wheelContent), var wheels = root["wheels"] as? [String: [String: Any]] {
            for (name, var spec) in wheels {
                if blocks.contains(.wheelSettings) { spec = spec.filter { $0.key == "title" || $0.key == "cells" } }
                if blocks.contains(.wheelContent) { spec["cells"] = nil; if name != Wheels.main { wheels[name] = nil; continue } }
                wheels[name] = spec.isEmpty ? nil : spec
            }
            root["wheels"] = wheels.isEmpty ? nil : wheels
        }
        if blocks.contains(.profiles) { root["apps"] = nil }   // DS Control's own Profile comes back with its interface keys
        // What belonged to a function or a Profile the reset took goes with it, as in every other write.
        return try Self.following(from: self, to: Self.validated(JSONSerialization.data(withJSONObject: root))).next
    }
}

extension ConfigTransaction {
    /// AC-SAFE: `reset <block>…` as a commit request — the top-level keys the blocks change, back to shipped, worked out
    /// from **`base`'s** content (the current configuration when they are the same, else that version in the history),
    /// so a retried op id makes the same request and is answered as a duplicate. A base that is not current is then
    /// refused as stale by `stage`, as for every commit.
    package func resetRequest(_ blocks: Set<ResetBlock>, base: String, current: Configuration, opId: String?,
                              actor: ConfigActor) throws -> ConfigCommitRequest {
        // AC-RED H6: a reset names what it puts back; none is no reset (it would only rewrite the files).
        guard !blocks.isEmpty else {
            throw ConfigProblem(.invalidOp, rule: "reset.blocks", ref: "reset", available: ResetBlock.allCases.map(\.rawValue))
        }
        var from = current
        if base != current.version, let content = history?.version(base), let data = try? JSONSerialization.data(withJSONObject: content),
           let found = try? Configuration.validated(data) {
            from = found; from.trash = current.trash; from.editedAt = current.editedAt
        }
        return ConfigCommitRequest(base: base, ops: Self.topLevelOps(from: from, to: try from.resetting(blocks)), opId: opId, actor: actor)
    }
}
