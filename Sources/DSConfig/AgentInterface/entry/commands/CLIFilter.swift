import Foundation

/// FILTER: the chain of filters laid over the 3D views, in `dsctl` — what the 滤镜 page will do: list the filters and
/// the chain, add a step, change one of its numbers, take one out, clear the chain, save it under a name, use or drop a
/// saved one, export a chain as text and import that text back. The page hears the change from the file and draws the
/// new chain at once, with a voice-coil cue (`ui/src/filter/stored.ts`).
package enum CLIFilter {
    static let commands: [CLICommand] = [
        .read("filter", "dsctl filter", most: 0) { c in list(c.current.filter) },
        .read("filter export", "dsctl filter export [saved]", most: 1) { c in try export(c.rest.first, in: c.current.filter) },
        .edit("filter add", "dsctl filter add <filter> [name=value …] [--check]") { c, draft in try add(c.rest, &draft) },
        .edit("filter set", "dsctl filter set <step> <name> <value> [--check]", most: 3) { c, draft in try set(c.rest, &draft) },
        .edit("filter remove", "dsctl filter remove <step> [--check]", most: 1) { c, draft in try remove(c.rest.first, &draft) },
        .edit("filter clear", "dsctl filter clear [--check]", most: 0) { _, draft in
            try draft.change { doc in doc.set(["filter", "current"], []) }
        },
        .edit("filter save", "dsctl filter save <new id> [--name N] [--check]", options: ["--name"], most: 1) { c, draft in
            try save(c.rest.first, name: c.args.name, &draft)
        },
        .edit("filter use", "dsctl filter use <saved> [--check]", most: 1) { c, draft in try use(c.rest.first, &draft) },
        .edit("filter drop", "dsctl filter drop <saved> [--check]", most: 1) { c, draft in try drop(c.rest.first, &draft) },
        .edit("filter import", "dsctl filter import <new id> <text> | --file <file> [--name N] [--check]", options: ["--file", "--name"]) { c, draft in
            try importChain(c.rest, text: c.args.values["--file"] == nil ? nil : try CLITheme.lines(c), name: c.args.name, &draft)
        },
    ]

    // MARK: Reading

    /// `real + comic ink=2` — or the dictionary's word for no filter.
    static func summary(_ chain: [FilterStep]) -> String {
        guard !chain.isEmpty else { return L10n.t("cli.filter.none.status") }
        return chain.map { step in
            ([step.id] + step.params.keys.sorted().map { "\($0)=\(CLIText.number(step.params[$0]!))" }).joined(separator: " ")
        }.joined(separator: " + ")
    }

    static func list(_ filter: Configuration.Filter) -> CLIReply {
        var lines = [L10n.t("cli.filter.title")]
        lines += CLIText.columns(FilterCatalog.all.map { entry in
            [entry.id, FilterCatalog.name(entry.id),
             entry.params.map { "\($0.name) \(CLIText.number($0.range.lowerBound))–\(CLIText.number($0.range.upperBound)) (\(CLIText.number($0.value)))" }.joined(separator: " · ")]
        }, indent: "  ")
        lines.append(L10n.t("cli.filter.current.status", ["chain": summary(filter.current)]))
        for (index, step) in filter.current.enumerated() {
            let numbers = FilterCatalog.params(step.id)!.map { "\($0.name)=\(CLIText.number(step.value($0.name)!))" }.joined(separator: " ")
            lines.append("  \(index + 1). \(FilterCatalog.name(step.id))  \(numbers)")
        }
        lines.append(L10n.t("cli.filter.mine.label", ["count": filter.mine.count, "max": Configuration.Filter.maxMine]))
        if filter.mine.isEmpty { lines.append("    " + L10n.t("cli.filter.mine.empty.status")) }
        else { lines += CLIText.columns(filter.mine.keys.sorted().map { [$0, filter.mine[$0]!.name, summary(filter.mine[$0]!.chain)] }, indent: "  ") }
        lines.append(L10n.t("cli.filter.more.hint"))
        return CLIReply(lines: lines, data: [
            "filters": FilterCatalog.all.map { entry in
                ["id": entry.id, "name": FilterCatalog.name(entry.id),
                 "params": entry.params.map { ["name": $0.name, "min": $0.range.lowerBound, "max": $0.range.upperBound, "step": $0.step, "value": $0.value] }] as [String: Any]
            },
            "current": filter.current.map(\.object),
            "mine": filter.mine.keys.sorted().map { ["id": $0, "name": filter.mine[$0]!.name, "chain": filter.mine[$0]!.chain.map(\.object)] as [String: Any] },
        ])
    }

    /// A saved chain by id or name.
    static func saved(_ word: String?, command: String, in filter: Configuration.Filter) throws -> (id: String, saved: SavedChain) {
        guard let word, !word.isEmpty else { throw CLIProblem.usage(command) }
        if let found = filter.mine[word] { return (word, found) }
        if let (id, found) = filter.mine.first(where: { $0.value.name == word }) { return (id, found) }
        var lines = [L10n.t("cli.filter.noSaved.error", ["saved": word])]
        if let near = CLISpell.nearest(word, in: filter.mine.keys.sorted()) { lines.append(L10n.t("cli.nearest.hint", ["name": near])) }
        lines.append(L10n.t("cli.filter.list.hint"))
        throw CLIProblem("NO_CHAIN", subject: word, lines)
    }

    /// A saved chain's share text, or the current chain's (named by `filter.current.name`).
    static func export(_ word: String?, in filter: Configuration.Filter) throws -> CLIReply {
        let (name, chain): (String, [FilterStep])
        if word == nil { (name, chain) = (L10n.t("filter.current.name"), filter.current) }
        else { let found = try saved(word, command: "filter export", in: filter); (name, chain) = (found.saved.name, found.saved.chain) }
        let text = FilterShare.encode(name: name, chain)
        return CLIReply(lines: [text], data: ["text": text, "name": name, "chain": chain.map(\.object)])
    }

    // MARK: Writing

    static func write(_ chain: [FilterStep], _ draft: inout CLIDraft) throws {
        try draft.change { doc in doc.set(["filter", "current"], chain.map(\.object)) }
    }

    static func filterID(_ word: String) throws -> String {
        let id = word.lowercased()
        guard FilterCatalog.params(id) != nil else {
            var lines = [L10n.t("cli.filter.none.error", ["filter": word, "filters": FilterCatalog.ids.joined(separator: ", ")])]
            if let near = CLISpell.nearest(word, in: FilterCatalog.ids) { lines.append(L10n.t("cli.nearest.hint", ["name": near])) }
            throw CLIProblem("NO_FILTER", subject: word, lines)
        }
        return id
    }

    /// One number for a step: a name the filter takes, a value in its range.
    static func number(_ id: String, _ name: String, _ value: String, command: String) throws -> (String, Double) {
        let specs = FilterCatalog.params(id)!
        guard let spec = specs.first(where: { $0.name == name.lowercased() }) else {
            throw CLIProblem("BAD_FIELD", subject: name, [L10n.t("cli.filter.field.error", ["filter": id, "field": name, "fields": specs.map(\.name).joined(separator: ", ")]),
                                                          CLIHelp.usageLine(command)])
        }
        guard let n = Double(value), n.isFinite, spec.range.contains(n) else {
            throw CLIProblem("BAD_VALUE", subject: value, [L10n.t("cli.filter.value.error", ["value": value, "field": spec.name,
                                                                                          "min": CLIText.number(spec.range.lowerBound), "max": CLIText.number(spec.range.upperBound)])])
        }
        return (spec.name, n)
    }

    static func add(_ words: [String], _ draft: inout CLIDraft) throws {
        guard let first = words.first else { throw CLIProblem.usage("filter add") }
        let id = try filterID(first)
        var step = FilterStep(id: id)
        for pair in words.dropFirst() {
            let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
            guard kv.count == 2 else { throw CLIProblem.usage("filter add") }
            let (name, n) = try number(id, kv[0], kv[1], command: "filter add")
            step.params[name] = n
        }
        var chain = draft.configuration.filter.current
        guard chain.count < FilterCatalog.chainMax else {
            throw CLIProblem("FULL", subject: id, [L10n.t("cli.filter.full.error", ["max": FilterCatalog.chainMax])])
        }
        chain.append(step)
        try write(chain, &draft)
    }

    /// A step of the current chain by its number in `dsctl filter` (1 is the first), or by its filter's id.
    static func step(_ word: String?, command: String, in chain: [FilterStep]) throws -> Int {
        guard let word, !word.isEmpty else { throw CLIProblem.usage(command) }
        if let n = Int(word), chain.indices.contains(n - 1) { return n - 1 }
        if let index = chain.firstIndex(where: { $0.id == word.lowercased() }) { return index }
        throw CLIProblem("NO_STEP", subject: word, [L10n.t("cli.filter.noStep.error", ["step": word, "count": chain.count]), L10n.t("cli.filter.list.hint")])
    }

    static func set(_ words: [String], _ draft: inout CLIDraft) throws {
        guard words.count == 3 else { throw CLIProblem.usage("filter set") }
        var chain = draft.configuration.filter.current
        let index = try step(words[0], command: "filter set", in: chain)
        let (name, n) = try number(chain[index].id, words[1], words[2], command: "filter set")
        chain[index].params[name] = n
        try write(chain, &draft)
    }

    static func remove(_ word: String?, _ draft: inout CLIDraft) throws {
        var chain = draft.configuration.filter.current
        chain.remove(at: try step(word, command: "filter remove", in: chain))
        try write(chain, &draft)
    }

    static func newID(_ id: String?, command: String, in filter: Configuration.Filter) throws -> String {
        guard let id, !id.isEmpty else { throw CLIProblem.usage(command) }
        guard Configuration.Filter.validID(id) else { throw CLIProblem("BAD_NAME", subject: id, [L10n.t("cli.filter.id.error", ["saved": id])]) }
        guard filter.mine[id] == nil else { throw CLIProblem("EXISTS", subject: id, [L10n.t("cli.filter.exists.error", ["saved": id])]) }
        guard filter.mine.count < Configuration.Filter.maxMine else {
            throw CLIProblem("FULL", subject: id, [L10n.t("cli.filter.mineFull.error", ["max": Configuration.Filter.maxMine])])
        }
        return id
    }
    static func checkName(_ name: String) throws -> String {
        guard ThemeLook.validName(name) else { throw CLIProblem("BAD_NAME", subject: name, [L10n.t("cli.filter.name.error", ["max": ThemeLook.nameLength])]) }
        return name
    }
    static func put(_ id: String, _ saved: SavedChain, _ draft: inout CLIDraft) throws {
        try draft.change { doc in doc.set(["filter", "mine", id], saved.object) }
    }

    static func save(_ word: String?, name: String?, _ draft: inout CLIDraft) throws {
        let filter = draft.configuration.filter
        let id = try newID(word, command: "filter save", in: filter)
        try put(id, SavedChain(name: try checkName(name ?? id), chain: filter.current), &draft)
    }

    static func use(_ word: String?, _ draft: inout CLIDraft) throws {
        try write(try saved(word, command: "filter use", in: draft.configuration.filter).saved.chain, &draft)
    }

    static func drop(_ word: String?, _ draft: inout CLIDraft) throws {
        let id = try saved(word, command: "filter drop", in: draft.configuration.filter).id
        try draft.change { doc in doc.set(["filter", "mine", id], nil) }
    }

    /// `filter export`'s text, saved under a new id. Its name is used unless `--name` gives another.
    static func importChain(_ words: [String], text file: String?, name: String?, _ draft: inout CLIDraft) throws {
        let id = try newID(words.first, command: "filter import", in: draft.configuration.filter)
        guard let text = file ?? (words.count > 1 ? words.dropFirst().joined(separator: " ") : nil) else { throw CLIProblem.usage("filter import") }
        let decoded: (name: String, chain: [FilterStep])
        do { decoded = try FilterShare.decode(text) }
        catch let problem as ThemeShare.Problem {
            throw CLIProblem("BAD_TEXT", subject: id, [L10n.t("cli.filter.import.error", ["reason": problem.text]), L10n.t("cli.filter.import.hint")])
        }
        try put(id, SavedChain(name: try checkName(name ?? decoded.name), chain: decoded.chain), &draft)
    }

    // MARK: Change lines

    /// `Filters: none → real + comic ink=2` · `Saved chain night (夜里的漫画) added: comic levels=4`.
    static let describer = CLIChanges.Describer(claims: { $0.first == Configuration.Filter.key }) { _, a, b in
        var out: [String] = []
        let (x, y) = (a.filter, b.filter)
        for id in Set(x.mine.keys).union(y.mine.keys).sorted() where x.mine[id] != y.mine[id] {
            switch (x.mine[id], y.mine[id]) {
            case (nil, let new?): out.append(L10n.t("cli.filter.added.status", ["saved": id, "name": new.name, "chain": summary(new.chain)]))
            case (_?, nil): out.append(L10n.t("cli.filter.dropped.status", ["saved": id]))
            case (let old?, let new?): out.append(L10n.t("cli.filter.changed.status", ["saved": id, "old": summary(old.chain), "new": "\(new.name) · \(summary(new.chain))"]))
            default: break
            }
        }
        if x.current != y.current { out.append(L10n.t("cli.filter.use.status", ["old": summary(x.current), "new": summary(y.current)])) }
        return out
    }
}
