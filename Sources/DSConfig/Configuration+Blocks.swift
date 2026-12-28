import Foundation

/// CFG-CORE: a top-level block of `config.json` that one domain owns (`haptics`, `light`, `dictation`, …).
///
/// A block lists its fields once; that one list parses the block strictly (unknown keys, wrong types and values out of
/// range reject the whole file), writes it (only what differs from the default, so a user who never touches it gets
/// no new bytes), and gives the page its setting rows. Adding a field = one line in the domain's own file.
/// The blocks themselves are listed once, in `Configuration.blocks`.
package protocol ConfigurationBlock: Equatable {
    static var key: String { get }
    static var fields: [ConfigurationField<Self>] { get }
    init()
    /// Checks across fields (e.g. a range's floor under its ceiling); runs after every field is read.
    func check(at path: String) throws
}

extension ConfigurationBlock {
    package func check(at path: String) throws {}

    package mutating func overlay(_ value: Configuration.JSON, at path: String) throws {
        try overlay(value, at: path, prefix: "")
        try check(at: path)
    }
    /// Fields named `group.name` are read from a nested object `group`.
    private mutating func overlay(_ value: Configuration.JSON, at path: String, prefix: String) throws {
        let level = Self.fields.filter { $0.name.hasPrefix(prefix) }
        let names = Set(level.map { String($0.name.dropFirst(prefix.count).split(separator: ".")[0]) })
        let supplied = try Configuration.object(value, path, keys: names)
        for name in supplied.keys.sorted() {
            let at = path + "." + name
            if let field = level.first(where: { $0.name == prefix + name }) {
                try field.parse(&self, supplied[name]!, at)
            } else {
                try overlay(supplied[name]!, at: at, prefix: prefix + name + ".")
            }
        }
    }
    /// Every field (`reference` nil), or only those that differ from `reference`.
    package func object(differingFrom reference: Self?) -> [String: Any] {
        var root: [String: Any] = [:]
        for field in Self.fields where reference.map({ !field.equal(self, $0) }) ?? true {
            guard let value = field.write(self) else { continue }   // an optional field left unset
            let parts = field.name.split(separator: ".").map(String.init)
            if parts.count == 1 { root[parts[0]] = value }
            else {
                var group = root[parts[0]] as? [String: Any] ?? [:]
                group[parts[1]] = value
                root[parts[0]] = group
            }
        }
        return root
    }
    package static var settings: [[String: Any]] {
        fields.map { field in field.setting.merging(["path": key + "." + field.name, "label": field.label]) { $1 } }
    }
}

/// One field of a block: how to read it, write it, compare it and show it.
package struct ConfigurationField<Block> {
    package let name: String
    package let label: String
    package let parse: (inout Block, Configuration.JSON, String) throws -> Void
    package let write: (Block) -> Any?
    package let equal: (Block, Block) -> Bool
    package let setting: [String: Any]

    package static func bool(_ name: String, _ label: String, _ key: WritableKeyPath<Block, Bool>) -> Self {
        .init(name: name, label: label, parse: { $0[keyPath: key] = try Configuration.bool($1, $2) },
              write: { $0[keyPath: key] }, equal: { $0[keyPath: key] == $1[keyPath: key] },
              setting: ["kind": "boolean", "min": NSNull(), "max": NSNull()])
    }
    package static func number(_ name: String, _ label: String, _ key: WritableKeyPath<Block, Double>, _ range: ClosedRange<Double>,
                       step: Double? = nil) -> Self {
        .init(name: name, label: label, parse: { $0[keyPath: key] = try Configuration.number($1, $2, range) },
              write: { $0[keyPath: key] }, equal: { $0[keyPath: key] == $1[keyPath: key] },
              setting: ["kind": "number", "min": range.lowerBound, "max": range.upperBound].merging(step.map { ["step": $0] } ?? [:]) { $1 })
    }
    package static func integer(_ name: String, _ label: String, _ key: WritableKeyPath<Block, Int>, _ range: ClosedRange<Int>) -> Self {
        .init(name: name, label: label,
              parse: { $0[keyPath: key] = Int(try Configuration.number($1, $2, Double(range.lowerBound)...Double(range.upperBound), integer: true)) },
              write: { $0[keyPath: key] }, equal: { $0[keyPath: key] == $1[keyPath: key] },
              setting: ["kind": "number", "min": range.lowerBound, "max": range.upperBound, "step": 1])
    }
    /// A number that may be left out: absent means "work it out" (e.g. the meter's automatic floor).
    package static func optionalNumber(_ name: String, _ label: String, _ key: WritableKeyPath<Block, Double?>, _ range: ClosedRange<Double>) -> Self {
        .init(name: name, label: label, parse: { $0[keyPath: key] = try Configuration.number($1, $2, range) },
              write: { $0[keyPath: key] }, equal: { $0[keyPath: key] == $1[keyPath: key] },
              setting: ["kind": "number", "min": range.lowerBound, "max": range.upperBound, "optional": true])
    }
    package static func choice(_ name: String, _ label: String, _ key: WritableKeyPath<Block, String>, _ options: [String],
                       labels: [String: String] = [:]) -> Self {
        .init(name: name, label: label, parse: { $0[keyPath: key] = try Configuration.choice($1, $2, options) },
              write: { $0[keyPath: key] }, equal: { $0[keyPath: key] == $1[keyPath: key] },
              setting: ["kind": "choice", "options": options.map { ["value": $0, "label": labels[$0] ?? $0] }])
    }
    /// Free text that must match `pattern` (e.g. a locale or a `#rrggbb` color); `kind` tells the page how to edit it.
    package static func text(_ name: String, _ label: String, _ key: WritableKeyPath<Block, String>, pattern: String, maxLength: Int,
                     kind: String = "text", options: [[String: String]]? = nil) -> Self {
        .init(name: name, label: label,
              parse: { $0[keyPath: key] = try Configuration.text($1, $2, matching: pattern, maxLength: maxLength) },
              write: { $0[keyPath: key] }, equal: { $0[keyPath: key] == $1[keyPath: key] },
              setting: ["kind": kind, "pattern": pattern].merging(options.map { ["options": $0] } ?? [:]) { $1 })
    }
}
