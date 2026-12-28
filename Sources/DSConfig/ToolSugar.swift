import DSBase
import Foundation

/// What a caller may write as a binding's value besides an action name, turned into the five operations before a plan
/// runs (BuildArena §7: the tool does the generic part, so an Agent states what it wants):
///
/// ```json
/// {"keys": "cmd+["}            a shortcut: a new `binding:<n>` macro with those key codes, and the slot bound to it
/// {"keys": [55, 33]}           the same by key code (also `{"keyCodes": [55, 33]}`)
/// {"text": "hello"}            types the text (`text:` action)
/// {"open": "com.apple.Safari"} opens an app or a path (`open:` action)
/// ```
///
/// And before anything runs, each binding's action name is checked against the actions that exist, so a typo is
/// answered with the actions the slot allows and the nearest name, at the operation that has it.
package enum ToolSugar {
    /// Whether an operation sets a binding (a slot, a combo, a system gesture) to `value`, or adds a combo or a system
    /// gesture with it; `with` is the same operation with another value.
    static func binding(_ op: ConfigOp) -> (ref: ConfigRef, value: Any, with: (Any) -> ConfigOp)? {
        switch op {
        case let .set(ref, field, value) where field.isEmpty:
            switch ref {
            case .slot, .combo, .gesture: return (ref, value, { .set(ref: ref, field: [], value: $0) })
            default: return nil
            }
        case let .add(collection, id, value):
            let ref: ConfigRef
            if collection == "gesture" { ref = .gesture(id) }
            else if collection.hasPrefix("combo:"),
                    case .profile(let p)? = try? ConfigRef.parse("profile:" + collection.dropFirst(6)) { ref = .combo(profile: p, trigger: id) }
            else { return nil }
            return (ref, value, { .add(collection: collection, id: id, value: $0) })
        default:
            return nil
        }
    }

    /// The operations with every value form turned into the five operations.
    package static func expand(_ ops: [ConfigOp], on configuration: Configuration) throws -> [ConfigOp] {
        try expanding(ops, on: configuration).ops
    }

    /// The expanded operations, and for each the index of the caller's operation it came from, so a problem names the
    /// operation the caller wrote (`op`), not one the tool made.
    package static func expanding(_ ops: [ConfigOp], on configuration: Configuration) throws -> (ops: [ConfigOp], origin: [Int]) {
        var out: [ConfigOp] = [], origin: [Int] = [], taken = Set(configuration.macros.keys)
        for (index, op) in ops.enumerated() {
            defer { while origin.count < out.count { origin.append(index) } }
            guard let (ref, value, with) = binding(op), let object = value as? [String: Any] else { out.append(op); continue }
            func fail(_ problem: ConfigProblem) -> ConfigProblem { var p = problem; p.op = index; return p }
            guard object.count == 1, let (key, inner) = object.first else { throw fail(typeProblem(ref, value)) }
            switch key {
            case "keys", "keyCodes":
                let codes: [Int]
                switch KeyNames.codes(inner) {
                case .success(let found): codes = found
                case .failure(let unknown):
                    throw fail(ConfigProblem(.invalidValue, rule: "value.keys", ref: ref.description,
                                             reason: L10n.t("app.configTransaction.keyName.error", ["key": unknown.token]),
                                             next: L10n.t("app.configTransaction.keyName.hint"), available: KeyNames.byCode.keys.sorted().map(KeyNames.name)))
                }
                var n = 1
                while taken.contains("binding:\(n)") { n += 1 }
                taken.insert("binding:\(n)")
                out.append(.add(collection: "macro", id: "binding:\(n)", value: ["keyCodes": codes]))
                out.append(with("binding:\(n)"))
            case "text":
                guard let text = inner as? String else { throw fail(typeProblem(ref, value)) }
                out.append(with(Configuration.Action.text(text).rawValue))
            case "open":
                guard let target = inner as? String else { throw fail(typeProblem(ref, value)) }
                out.append(with(Configuration.Action.open(target).rawValue))
            default:
                throw fail(typeProblem(ref, value))
            }
        }
        return (out, origin)
    }

    /// A problem about an expanded operation, told about the caller's operation it came from (none when there was one).
    package static func mapped(_ problems: [ConfigProblem], origin: [Int], given: Int) -> [ConfigProblem] {
        problems.map { problem in
            var p = problem
            if let op = p.op { p.op = given > 1 && op < origin.count ? origin[op] : (given > 1 ? op : nil) }
            return p
        }
    }

    /// Each binding's action, before the validator: a value that is no action name, or a name no action has.
    package static func checkActions(_ ops: [ConfigOp], on configuration: Configuration) throws {
        var macros = Set(configuration.macros.keys).union(configuration.sequences.keys)
        for (index, op) in ops.enumerated() {
            if case let .add("macro", id, _) = op { macros.insert(id) }
            guard let (ref, value, _) = binding(op) else { continue }
            guard let name = value as? String else { var p = typeProblem(ref, value); p.op = index; throw p }
            if let action = Configuration.Action(rawValue: name) {
                // A macro action names a macro that must exist (the validator says so too, less plainly).
                if case .user = action, !macros.contains(name) { throw unknown(name, ref, configuration, macros, index) }
                if case .binding = action, !macros.contains(name) { throw unknown(name, ref, configuration, macros, index) }
                continue
            }
            throw unknown(name, ref, configuration, macros, index)
        }
    }

    /// What a value is, in the words JSON uses (`string`, `number` …), for the refusal of an action of the wrong type.
    static func kind(of value: Any?) -> String {   // l10n: data (JSON type names)
        switch value {
        case is String: return "string"
        case let number as NSNumber: return number.isJSONBoolean ? "boolean" : "number"
        case is [String: Any]: return "object"
        case is [Any]: return "array"
        default: return "unknown"
        }
    }

    static func typeProblem(_ ref: ConfigRef, _ value: Any) -> ConfigProblem {
        ConfigProblem(.invalidValue, rule: "value.type", ref: ref.description,
                      reason: L10n.t("app.configTransaction.actionType.error", ["kind": kind(of: value)]),
                      next: L10n.t("app.configTransaction.actionType.hint"))
    }

    static func unknown(_ name: String, _ ref: ConfigRef, _ configuration: Configuration, _ macros: Set<String>, _ index: Int) -> ConfigProblem {
        let allowed = allowedActions(ref, configuration) + macros.filter { $0.hasPrefix("user:") }.sorted()
        let near = nearest(name, in: allowed)
        var problem = ConfigProblem(.invalidValue, rule: "value.action", ref: ref.description,
                                    reason: L10n.t("app.configTransaction.unknownAction.error", ["action": name]),
                                    next: near.map { L10n.t("app.configTransaction.didYouMean.hint", ["action": $0]) }
                                        ?? L10n.t("app.configTransaction.unknownAction.hint"),
                                    available: allowed)
        problem.op = index
        return problem
    }

    /// The actions a binding may take, as the catalog has them (asked of the validator): a slot's own list; for a combo
    /// or a system gesture, every action (the validator still decides which fit that gesture).
    static func allowedActions(_ ref: ConfigRef, _ configuration: Configuration) -> [String] {
        let catalog = Configuration.catalog
        if case let .slot(p, slot, macro) = ref {
            let slots: [[String: Any]]
            if p == Configuration.selfApp, !macro { slots = (catalog["selfProfile"] as? [String: Any])?["baseSlots"] as? [[String: Any]] ?? [] }
            else { slots = catalog[macro ? "macroSlots" : "baseSlots"] as? [[String: Any]] ?? [] }
            if let found = slots.first(where: { $0["id"] as? String == slot })?["allowedActions"] as? [String] { return found }
        }
        if case .gesture = ref { return Configuration.Action.allCases.map(\.rawValue) }
        return (catalog["actions"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
    }

    /// The closest name by case-insensitive equality, then edit distance (at most a third of the name's length).
    package static func nearest(_ name: String, in names: [String]) -> String? {
        let lower = name.lowercased()
        if let same = names.first(where: { $0.lowercased() == lower }) { return same }
        func distance(_ a: [Character], _ b: [Character]) -> Int {
            var row = Array(0...b.count)
            for i in 1...max(a.count, 1) where !a.isEmpty {
                var previous = row[0]; row[0] = i
                for j in 1...max(b.count, 1) where !b.isEmpty {
                    let current = row[j]
                    row[j] = min(row[j] + 1, row[j - 1] + 1, previous + (a[i - 1] == b[j - 1] ? 0 : 1))
                    previous = current
                }
            }
            return row[b.count]
        }
        // Nothing to go on, or two names as near as each other: no guess (audit 11-30: an empty key name came back as
        // `Did you mean: p?`, the first one-letter key).
        guard !name.isEmpty else { return nil }
        let scored = names.map { ($0, distance(Array(lower), Array($0.lowercased()))) }
        guard let d = scored.map(\.1).min(), d <= max(1, name.count / 3) else { return nil }
        let best = Set(scored.filter { $0.1 == d }.map(\.0))
        return best.count == 1 ? best.first : nil
    }
}
