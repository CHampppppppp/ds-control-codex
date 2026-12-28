import Foundation

/// AC-CLI (card rule 9, maintainer 2026-11-26, PICK requirement 14): blocks only a person may change. An Agent's
/// `plan`, `commit`, the five single-operation commands, `reset` and `revert` are refused as `HUMAN_ONLY` when they
/// would touch one; reading them (`show`, `describe`, `schema` …) is fine.
///
/// `agent` (the Agent's own permission levels) is added to the configuration by PICK-AGENT; it is registered here
/// before it exists, so the refusal comes first and an Agent never sees `UNKNOWN_REF` and tries a way round.
///
/// Two checks, so neither the way an operation is written nor its effect can slip past:
/// 1. by what the operation names (`ref`, `field`, the collection of `add`, the block of `reset`);
/// 2. by what the commit would change: every path of its diff (a `set global` of everything, a `revert`).
/// This is the first layer only: an Agent writing `config.json` itself is PICK-AGENT's to catch (a looser level only
/// takes effect after a physical confirmation on the controller).
package enum ToolHumanOnly {
    package static let blocks: Set<String> = ["agent"]

    /// The top-level key (or, inside a Profile, the section) an operation names, when its form says.
    package static func roots(of op: ConfigOp) -> [String] {
        func ref(_ r: ConfigRef, _ field: [String]) -> [String] {
            switch r {
            case .global, .profile: field.first.map { [$0] } ?? []
            case .block(let name): [name]
            case .setting(let path): path.first.map { [$0] } ?? []
            case let .slot(_, _, macro): [macro ? "macro" : "base"]
            case .macro: ["macros"]
            case .combo: ["triggers"]
            case .wheel: ["wheels"]
            case .wheelItem(let wheel, _): [wheel == Configuration.Wheels.main ? "wheel" : "wheels"]
            case .gesture: ["input"]
            case .asset: []
            }
        }
        switch op {
        case let .set(r, field, _), let .unset(r, field): return ref(r, field)
        case .remove(let r), .rename(let r, _): return ref(r, [])
        case let .add(collection, id, _):
            switch collection {
            case "profile": return ["apps"]
            case "macro": return ["macros"]
            case "wheel": return ["wheels"]
            case "gesture": return ["input"]
            default:
                if collection.hasPrefix("combo:") { return ["triggers"] }
                if collection.hasPrefix("wheel:") { return ["wheels"] }
                return [collection, id]
            }
        }
    }

    /// The block a diff path is in: its first key, or inside a Profile (`apps/<id>/…`) the key after the id.
    package static func blocksTouched(by path: [String]) -> [String] {
        guard let first = path.first else { return [] }
        return first == "apps" && path.count > 2 ? [first, path[2]] : [first]
    }

    static func refused(_ name: String) -> ToolProblem { ToolProblem(.humanOnly, ref: "block:" + name, values: ["block": name]) }

    /// Check 1: the operations as written.
    package static func check(_ ops: [ConfigOp], blocks: Set<String> = blocks) throws {
        for op in ops { if let hit = roots(of: op).first(where: blocks.contains) { throw refused(hit) } }
    }
    /// Check 2: what the commit would change.
    package static func check(_ diff: [ConfigChange], blocks: Set<String> = blocks) throws {
        for change in diff { if let hit = blocksTouched(by: change.path).first(where: blocks.contains) { throw refused(hit) } }
    }
    /// `reset <block>…`.
    package static func check(resetting names: [String], blocks: Set<String> = blocks) throws {
        if let hit = names.first(where: blocks.contains) { throw refused(hit) }
    }
}
