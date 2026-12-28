import Foundation

/// FILTER: the chain of filters laid over the 3D views, and the player's saved chains, in `config.json` — a block of its
/// own beside `theme` (the maintainer, 2026-12-06: any theme × any chain):
///
///     "filter": {
///       "current": [ { "id": "real" }, { "id": "comic", "ink": 2 } ],
///       "mine": { "night-comic": { "name": "夜里的漫画", "chain": [ { "id": "comic", "levels": 4 } ] } }
///     }
///
/// A step is a filter's id and any of its numbers (a missing one is the filter's default). The whole block is optional
/// and so is each of its fields: a file without it has the empty chain, which draws exactly what it drew before.
/// The rules are `ui/src/filter/model.ts`'s, the same on both sides: `ui/src/filter/stored.test.ts` reads this file and
/// fails when the filters or their numbers differ, and both sides run `ui/src/filter/cases.json`.
/// 恢复默认 leaves the block alone, like `theme`.
extension Configuration {
    package struct Filter: Equatable {
        package static let key = "filter"
        /// How many chains of their own a player keeps (as many as themes).
        package static let maxMine = 32
        package var current: [FilterStep] = []
        package var mine: [String: SavedChain] = [:]
        package init() {}

        /// An id for a saved chain: lower-case letters, digits and hyphens (as a theme of one's own).
        package static func validID(_ id: String) -> Bool { id.range(of: "^[a-z][a-z0-9-]{0,23}$", options: .regularExpression) != nil }

        static func parse(_ value: JSON) throws -> Filter {
            let fields = try Configuration.object(value, key, keys: ["current", "mine"])
            var filter = Filter()
            if let current = fields["current"] { filter.current = try FilterStep.chain(current, at: key + ".current") }
            if let mine = fields["mine"] {
                guard case .object(let entries) = mine else { throw Invalid(key + ".mine", L10n.t("app.config.filter.mine.shape.error")) }
                guard entries.count <= maxMine else { throw Invalid(key + ".mine", L10n.t("app.config.filter.mine.full.error", ["max": maxMine])) }
                for (id, entry) in entries {
                    let at = key + ".mine." + id
                    guard validID(id) else { throw Invalid(at, L10n.t("app.config.filter.mine.id.error")) }
                    filter.mine[id] = try SavedChain.parse(entry, at: at)
                }
            }
            return filter
        }
        /// Every field (`reference` nil), or only those that differ from it.
        func object(differingFrom reference: Filter?) -> [String: Any] {
            var root: [String: Any] = [:]
            if reference.map({ $0.current != current }) ?? true { root["current"] = current.map(\.object) }
            if reference.map({ $0.mine != mine }) ?? true { root["mine"] = mine.mapValues(\.object) }
            return root
        }
    }
}

extension Configuration.Block {
    /// FILTER: the `filter` entry of `Configuration.blocks`. Not a field list: a chain is an ordered list of steps.
    package static let filter = Configuration.Block(filterKey: Configuration.Filter.key)
    private init(filterKey: String) {
        key = filterKey
        parse = { value, c in c.filter = try Configuration.Filter.parse(value) }
        write = { c, reference in c.filter.object(differingFrom: reference?.filter) }
        rows = { [] }
    }
}

/// The filters and their numbers: `filterParams` of `ui/src/filter/model.ts`, value for value.
package enum FilterCatalog {
    package struct Param: Equatable {
        package let name: String
        package let range: ClosedRange<Double>
        package let step: Double
        package let value: Double
    }
    /// In the order the page lists them. 2026-12-06: 油画 holds 梵高 (its `swirl`), there is no 全息 filter.
    package static let all: [(id: String, params: [Param])] = [
        ("pixel", [Param(name: "size", range: 2...24, step: 1, value: 6), Param(name: "levels", range: 2...16, step: 1, value: 6)]),
        ("ascii", [Param(name: "cell", range: 8...28, step: 1, value: 14)]),
        ("comic", [Param(name: "levels", range: 2...6, step: 1, value: 3), Param(name: "ink", range: 0...4, step: 0.5, value: 1.5), Param(name: "dots", range: 0...1, step: 0.05, value: 0.5)]),
        ("oil", [Param(name: "radius", range: 2...8, step: 1, value: 4), Param(name: "swirl", range: 0...1, step: 0.05, value: 0)]),
        ("real", [Param(name: "light", range: 0...1, step: 0.05, value: 0.6)]),
    ]
    package static var ids: [String] { all.map(\.id) }
    package static func params(_ id: String) -> [Param]? { all.first { $0.id == id }?.params }
    /// The longest chain kept (`CHAIN_MAX`).
    package static let chainMax = 8
    /// The name a player reads, from the dictionary.
    package static func name(_ id: String) -> String { L10n.t("filter.\(id).name") }
}

/// One step of a chain: a filter and the numbers that differ from its defaults.
package struct FilterStep: Equatable {
    package var id: String
    package var params: [String: Double]
    package init(id: String, params: [String: Double] = [:]) { self.id = id; self.params = params }

    /// A number by name: its own, or the filter's default.
    package func value(_ name: String) -> Double? { params[name] ?? FilterCatalog.params(id)?.first { $0.name == name }?.value }

    static func parse(_ value: Configuration.JSON, at path: String) throws -> FilterStep {
        guard case .object(let raw) = value else { throw Configuration.Invalid(path, L10n.t("app.config.json.object.shape.error")) }
        guard let id = raw["id"]?.text, let specs = FilterCatalog.params(id) else {
            throw Configuration.Invalid(path + ".id", L10n.t("app.config.json.choice.error", ["options": FilterCatalog.ids.joined(separator: " / ")]))
        }
        let fields = try Configuration.object(value, path, keys: Set(["id"] + specs.map(\.name)))
        var params: [String: Double] = [:]
        for spec in specs { if let given = fields[spec.name] { params[spec.name] = try Configuration.number(given, path + "." + spec.name, spec.range) } }
        return FilterStep(id: id, params: params)
    }
    static func chain(_ value: Configuration.JSON, at path: String) throws -> [FilterStep] {
        guard case .array(let items) = value else { throw Configuration.Invalid(path, L10n.t("app.config.filter.chain.shape.error")) }
        guard items.count <= FilterCatalog.chainMax else { throw Configuration.Invalid(path, L10n.t("app.config.filter.chain.long.error", ["max": FilterCatalog.chainMax])) }
        return try items.enumerated().map { try parse($1, at: "\(path).\($0)") }
    }
    /// One chain as the page or `dsctl` hands it over: the same checks as the file's.
    package static func chain(object: Any) throws -> [FilterStep] {
        guard JSONSerialization.isValidJSONObject(object) else { throw Configuration.Invalid("filter", L10n.t("app.config.filter.chain.shape.error")) }
        var parser = try Configuration.Parser(JSONSerialization.data(withJSONObject: object))
        return try chain(parser.parse(), at: "filter")
    }

    /// As written in `config.json`: the id, then the numbers that were given (integers without a point).
    package var object: [String: Any] {
        var out: [String: Any] = ["id": id]
        for (name, value) in params { out[name] = value == value.rounded() ? Int(value) as Any : value as Any }
        return out
    }
}

/// A chain the player saved under a name.
package struct SavedChain: Equatable {
    package var name: String
    package var chain: [FilterStep]
    package init(name: String, chain: [FilterStep]) { self.name = name; self.chain = chain }

    static func parse(_ value: Configuration.JSON, at path: String) throws -> SavedChain {
        let fields = try Configuration.object(value, path, keys: ["name", "chain"])
        guard let name = fields["name"]?.text, ThemeLook.validName(name) else {
            throw Configuration.Invalid(path + ".name", L10n.t("app.config.filter.mine.name.error", ["max": ThemeLook.nameLength]))
        }
        guard let chain = fields["chain"] else { throw Configuration.Invalid(path + ".chain", L10n.t("app.config.theme.look.missing.error")) }
        return SavedChain(name: name, chain: try FilterStep.chain(chain, at: path + ".chain"))
    }
    var object: [String: Any] { ["name": name, "chain": chain.map(\.object)] }
}

/// FILTER: a chain as a short text, `dsfilter:1/real+comic:ink=2,levels=4/夜里的漫画` — the same format as
/// `ui/src/filter/share.ts`. Steps are joined by `+`; a step is its id, then `:` and its numbers as `name=value`
/// joined by `,` (only those that differ from the defaults). An empty chain is written as nothing between the slashes.
/// The name is the rest of the text as written. What is wrong is said by a dictionary key the page shares.
package enum FilterShare {
    package static let prefix = "dsfilter:"
    package static let version = 1

    package static func encode(name: String, _ chain: [FilterStep]) -> String {
        let steps = chain.map { step -> String in
            let numbers = step.params.keys.sorted().map { "\($0)=\(CLIText.number(step.params[$0]!))" }
            return numbers.isEmpty ? step.id : step.id + ":" + numbers.joined(separator: ",")
        }
        return "\(prefix)\(version)/\(steps.joined(separator: "+"))/\(name)"
    }

    /// The name and the chain, or what is wrong.
    package static func decode(_ input: String) throws -> (name: String, chain: [FilterStep]) {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasPrefix(prefix) else { throw ThemeShare.Problem(key: "filter.share.prefix.error", values: ["prefix": prefix]) }
        let parts = text.dropFirst(prefix.count).split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.first == String(version) else { throw ThemeShare.Problem(key: "filter.share.version.error", values: ["version": parts.first ?? "", "known": String(version)]) }
        guard parts.count >= 3 else { throw ThemeShare.Problem(key: "filter.share.parts.error", values: [:]) }
        let name = parts[2...].joined(separator: "/")
        var chain: [FilterStep] = []
        for word in parts[1].split(separator: "+", omittingEmptySubsequences: false).map(String.init) where !parts[1].isEmpty {
            let pieces = word.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard let specs = FilterCatalog.params(pieces[0]) else {
                throw ThemeShare.Problem(key: "filter.share.id.error", values: ["value": pieces[0], "options": FilterCatalog.ids.joined(separator: ", ")])
            }
            var params: [String: Double] = [:]
            if pieces.count == 2 {
                for pair in pieces[1].split(separator: ",", omittingEmptySubsequences: false) {
                    let kv = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
                    guard kv.count == 2, let spec = specs.first(where: { $0.name == kv[0] }), params[kv[0]] == nil,
                          kv[1].range(of: #"^-?\d+(\.\d+)?$"#, options: .regularExpression) != nil, let n = Double(kv[1]), spec.range.contains(n) else {
                        throw ThemeShare.Problem(key: "filter.share.number.error", values: ["value": String(pair), "filter": pieces[0]])
                    }
                    params[kv[0]] = n
                }
            }
            chain.append(FilterStep(id: pieces[0], params: params))
        }
        guard chain.count <= FilterCatalog.chainMax else { throw ThemeShare.Problem(key: "filter.share.long.error", values: ["max": String(FilterCatalog.chainMax)]) }
        guard ThemeLook.validName(name) else { throw ThemeShare.Problem(key: "theme.share.name.error", values: ["max": String(ThemeLook.nameLength)]) }
        return (name, chain)
    }
}
