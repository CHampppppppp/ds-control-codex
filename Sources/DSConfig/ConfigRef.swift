import Foundation

/// AC-CORE: an object of the configuration, named by type and name, never by an array index (design 4.1).
///
/// ```text
/// global                          the whole configuration (Global and its blocks)
/// profile:default                 Global's bindings (one name only: `profile:global` is refused with a pointer here)
/// profile:<bundle id>             an app's Profile
/// profile:<p>/slot:<slot>         a button slot of the base layer (slot names as in the catalog)
/// profile:<p>/macro-slot:<slot>   a button slot of the L1 macro layer
/// macro:<id>                      a macro (`cmd_grave`, `user:<name>` …)
/// combo:<p>/<trigger>             a combo (`seq:` / `hold:` / `double:` / `chord:` …)
/// wheel:<name>                    a wheel's settings
/// wheel:<name>/item:<slot>        a wheel's droplet
/// gesture:<trigger>               a system gesture (`input.gestures`)
/// block:<name>                    a top-level block: haptics, light, triggerEffects, input, reminders, wheels …
/// setting:<path>                  any field by its path (`light.brightness`, or `light/apps/com.x` when a name has dots)
/// asset:<path>                    a file in `assets/` (read only)
/// ```
package enum ConfigRef: Equatable, Hashable, CustomStringConvertible {
    case global
    case profile(String)
    case slot(profile: String, slot: String, macro: Bool)
    case macro(String)
    case combo(profile: String, trigger: String)
    case wheel(String)
    case wheelItem(wheel: String, slot: String)
    case gesture(String)
    case block(String)
    case setting([String])
    case asset(String)

    /// The name Global goes by in a reference.
    package static let defaultProfile = "default"

    package var description: String {
        switch self {
        case .global: "global"
        case .profile(let p): "profile:" + p
        case let .slot(p, s, macro): "profile:\(p)/\(macro ? "macro-slot" : "slot"):\(s)"
        case .macro(let id): "macro:" + id
        case let .combo(p, t): "combo:\(p)/\(t)"
        case .wheel(let w): "wheel:" + w
        case let .wheelItem(w, s): "wheel:\(w)/item:\(s)"
        case .gesture(let t): "gesture:" + t
        case .block(let b): "block:" + b
        case .setting(let path): "setting:" + (path.contains { $0.contains(".") } ? path.joined(separator: "/") : path.joined(separator: "."))
        case .asset(let a): "asset:" + a
        }
    }

    /// A field path: dotted, or split by `/` when a name in it has dots (a bundle id).
    package static func fieldPath(_ text: String) -> [String] {
        text.split(separator: text.contains("/") ? "/" : ".", omittingEmptySubsequences: false).map(String.init)
    }

    package static func parse(_ text: String) throws -> ConfigRef {
        func bad() -> ConfigProblem { .init(.invalidRef, rule: "ref.grammar", ref: text, available: Schema.refForms) }
        guard !text.isEmpty, text.utf8.count <= 512, !text.unicodeScalars.contains(where: { $0.value < 0x20 }) else { throw bad() }
        if text == "global" { return .global }
        guard let colon = text.firstIndex(of: ":") else { throw bad() }
        let kind = String(text[..<colon]), rest = String(text[text.index(after: colon)...])
        guard !rest.isEmpty else { throw bad() }
        func profile(_ name: String) -> String { name }
        switch kind {
        case "profile":
            if let slash = rest.firstIndex(of: "/") {
                let p = profile(String(rest[..<slash])), tail = String(rest[rest.index(after: slash)...])
                for (prefix, macro) in [("slot:", false), ("macro-slot:", true)] where tail.hasPrefix(prefix) {
                    let slot = String(tail.dropFirst(prefix.count))
                    guard !p.isEmpty, !slot.isEmpty else { throw bad() }
                    return .slot(profile: p, slot: slot, macro: macro)
                }
                throw bad()
            }
            return .profile(profile(rest))
        case "macro": return .macro(rest)
        case "combo":
            guard let slash = rest.firstIndex(of: "/") else { throw bad() }
            let p = profile(String(rest[..<slash])), trigger = String(rest[rest.index(after: slash)...])
            guard !p.isEmpty else { throw bad() }
            guard let parsed = Bindings.Trigger(trigger) else { throw Self.badTrigger(trigger, in: text) }
            return .combo(profile: p, trigger: parsed.key)
        case "wheel":
            if let range = rest.range(of: "/item:") {
                let w = String(rest[..<range.lowerBound]), slot = String(rest[range.upperBound...])
                guard !w.isEmpty, !slot.isEmpty else { throw bad() }
                return .wheelItem(wheel: w, slot: slot)
            }
            return .wheel(rest)
        case "gesture":
            guard let parsed = Bindings.Trigger(rest) else { throw Self.badTrigger(rest, in: text) }
            return .gesture(parsed.key)
        case "block": return .block(rest)
        case "setting":
            let path = fieldPath(rest)
            guard !path.contains(where: \.isEmpty) else { throw bad() }
            return .setting(path)
        case "asset": return .asset(rest)
        default: throw bad()
        }
    }

    /// A trigger that does not parse: the gesture kinds when the kind is wrong, else the input names it may use.
    package static func badTrigger(_ trigger: String, in ref: String) -> ConfigProblem {
        let kinds = ["tap", "hold", "double", "chord", "seq"]
        let kind = trigger.split(separator: ":").first.map(String.init) ?? ""
        let names = Bindings.buttons + Bindings.sticks + Bindings.fulls + Bindings.edges + Array(Bindings.touch.keys).sorted()
        guard kinds.contains(kind) else {
            return .init(.invalidRef, rule: "ref.trigger", ref: ref, next: L10n.t("app.configTransaction.triggerKind.hint"),
                         available: kinds.map { $0 + ":" }, values: ["trigger": trigger])
        }
        let body = String(trigger.dropFirst(kind.count + 1))
        let unknown = body.split(whereSeparator: { "+,>@".contains($0) }).map(String.init)
            .filter { !names.contains($0) && Double($0) == nil }
        return .init(.invalidRef, rule: "ref.trigger", ref: ref,
                     reason: L10n.t("app.configTransaction.triggerInput.error", ["trigger": trigger, "input": unknown.first ?? body]),
                     next: L10n.t("app.configTransaction.triggerInput.hint"), available: names, values: ["trigger": trigger])
    }

    /// The Profile a reference is in (`default` for Global).
    var profileName: String? {
        switch self {
        case .profile(let p), .slot(let p, _, _), .combo(let p, _): p
        default: nil
        }
    }
}

// MARK: - Where a reference is in the document

/// The configuration as operations see it: `Configuration.object()` (every Global value written out; a Profile as its
/// differences from Global, as the file has it), without what belongs in `local.json`.
package struct ConfigDocument {
    package var root: [String: Any]
    package init(_ configuration: Configuration) {
        root = configuration.object()
        for key in Configuration.localKeys { root[key] = nil }
    }
    package init(root: [String: Any]) { self.root = root }

    package func value(at path: [String]) -> Any? {
        var node: Any? = root
        for key in path { node = (node as? [String: Any])?[key]; if node == nil { return nil } }
        return node
    }
    /// Sets (or with nil removes) the value at `path`, making the objects on the way.
    package mutating func set(_ path: [String], _ value: Any?) {
        func put(_ node: Any?, _ rest: ArraySlice<String>) -> Any? {
            guard let key = rest.first else { return value }
            var object = node as? [String: Any] ?? [:]
            object[key] = put(object[key], rest.dropFirst())
            return object
        }
        if path.isEmpty { root = value as? [String: Any] ?? [:]; return }
        root = put(root, path[...]) as? [String: Any] ?? [:]
    }

    package var data: Data { (try? JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])) ?? Data("{}".utf8) }
}

extension ConfigRef {
    /// Where the object is in the document, after checking that it exists in `configuration`; an unknown name is
    /// refused with the names that exist.
    package func path(in configuration: Configuration) throws -> [String] {
        let ref = description
        func unknown(_ available: [String]) -> ConfigProblem { .init(.unknownRef, rule: "ref.exists", ref: ref, available: available.sorted()) }
        func profilePath(_ p: String) throws -> [String] {
            if p == Self.defaultProfile { return [] }
            guard configuration.apps[p] != nil else {
                let available = ([Self.defaultProfile] + configuration.apps.keys).sorted()
                if p == "global" {
                    throw ConfigProblem(.unknownRef, rule: "ref.exists", ref: ref, next: L10n.t("app.configTransaction.globalName.hint"), available: available)
                }
                // A Profile is made with `add profile` first; the reply says exactly that, with the operation.
                let fix = CanonicalJSON.encode(["op": "add", "collection": "profile", "id": p, "value": [String: Any]()])
                var problem = ConfigProblem(.unknownRef, rule: "ref.profile", ref: ref, reason: L10n.t("app.configTransaction.noProfile.error", ["profile": p]),
                                            next: L10n.t("app.configTransaction.noProfile.hint", ["profile": p]), available: available)
                problem.fix = fix
                throw problem
            }
            return ["apps", p]
        }
        func profileConfiguration(_ p: String) -> Configuration { p == Self.defaultProfile ? configuration : configuration.apps[p]! }
        switch self {
        case .global: return []
        case .profile(let p): return try profilePath(p)
        case let .slot(p, slot, macro):
            let base = try profilePath(p)
            let slots = macro ? Configuration.builtIn.macro.keys : Configuration.builtIn.base.keys
            guard slots.contains(slot) else { throw unknown(Array(slots)) }
            return base + [macro ? "macro" : "base", slot]
        case .macro(let id):
            guard configuration.macros[id] != nil || configuration.sequences[id] != nil else {
                throw unknown(Array(configuration.macros.keys) + Array(configuration.sequences.keys))
            }
            return ["macros", id]
        case let .combo(p, trigger):
            let base = try profilePath(p)
            let triggers = profileConfiguration(p).triggers
            guard let key = Bindings.Trigger(trigger), triggers[key] != nil else { throw unknown(triggers.keys.map(\.key)) }
            return base + ["triggers", trigger]
        case .wheel(let name):
            guard configuration.wheels.specs[name] != nil else { throw unknown(Array(configuration.wheels.specs.keys)) }
            return ["wheels", name]
        case let .wheelItem(name, slot):
            guard configuration.wheels.specs[name] != nil else { throw unknown(Array(configuration.wheels.specs.keys)) }
            guard WheelSlot.allCases.map({ String(describing: $0) }).contains(slot) else { throw unknown(WheelSlot.allCases.map { String(describing: $0) }) }
            return name == Configuration.Wheels.main ? ["wheel", slot] : ["wheels", name, "cells", slot]
        case .gesture(let trigger):
            let gestures = configuration.input.gestures
            guard let key = Bindings.Trigger(trigger), gestures[key] != nil else { throw unknown(gestures.keys.map(\.key)) }
            return ["input", "gestures", trigger]
        case .block(let name):
            let names = Configuration.blocks.map(\.key) + ["parameters"]
            guard names.contains(name) else { throw unknown(names) }
            return [name]
        case .setting(let path):
            let roots = Configuration.rootKeys.subtracting(Configuration.localKeys)
            guard let first = path.first, roots.contains(first) else { throw unknown(Array(roots)) }
            return path
        case .asset:
            throw ConfigProblem(.readOnly, rule: "ref.readOnly", ref: ref)
        }
    }
}
