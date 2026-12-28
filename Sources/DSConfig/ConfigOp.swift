import Foundation

/// AC-CORE: the five atomic operations (design 4.2). Higher-level changes are made of these.
///
/// JSON form (what `plan` and `commit` take, and what the history records):
/// ```json
/// {"op":"set",    "ref":"profile:default/slot:cross", "value":"mouse_left"}
/// {"op":"set",    "ref":"block:light", "field":"brightness", "value":0.5}
/// {"op":"unset",  "ref":"setting:light.brightness"}
/// {"op":"add",    "collection":"macro", "id":"user:copy", "value":{"keyCodes":[55,8]}}
/// {"op":"remove", "ref":"macro:user:copy"}
/// {"op":"rename", "ref":"macro:user:copy", "newId":"user:copy2"}
/// ```
/// `field` is a path under the object (`a.b`, or `a/b` when a name has dots); without it the object itself.
package enum ConfigOp {
    case set(ref: ConfigRef, field: [String], value: Any)
    case unset(ref: ConfigRef, field: [String])
    case add(collection: String, id: String, value: Any)
    case remove(ref: ConfigRef)
    case rename(ref: ConfigRef, newId: String)

    package static let names = ["set", "unset", "add", "remove", "rename"]
    /// What `add` adds to: `profile`, `macro`, `wheel`, `gesture`, `combo:<profile>`, `wheel:<name>` (a droplet).
    package static let collections = ["profile", "macro", "wheel", "gesture", "combo:<profile>", "wheel:<name>"]

    package init(json: Any) throws {
        func invalid(_ ref: String? = nil) -> ConfigProblem { .init(.invalidOp, rule: "op.shape", ref: ref, available: Self.names) }
        guard let o = json as? [String: Any], let name = o["op"] as? String else { throw invalid() }
        func text(_ key: String) throws -> String {
            guard let value = o[key] as? String, !value.isEmpty else { throw invalid(o["ref"] as? String) }
            return value
        }
        func field() throws -> [String] {
            guard let value = o["field"] else { return [] }
            guard let text = value as? String, !text.isEmpty else { throw invalid(o["ref"] as? String) }
            let path = ConfigRef.fieldPath(text)
            guard !path.contains(where: \.isEmpty) else { throw invalid(o["ref"] as? String) }
            return path
        }
        let allowed: Set<String>
        switch name {
        case "set":
            guard let value = o["value"] else { throw invalid(o["ref"] as? String) }
            self = .set(ref: try ConfigRef.parse(text("ref")), field: try field(), value: value); allowed = ["op", "ref", "field", "value"]
        case "unset": self = .unset(ref: try ConfigRef.parse(text("ref")), field: try field()); allowed = ["op", "ref", "field"]
        case "add":
            self = .add(collection: try text("collection"), id: try text("id"), value: o["value"] ?? [String: Any]())
            allowed = ["op", "collection", "id", "value"]
        case "remove": self = .remove(ref: try ConfigRef.parse(text("ref"))); allowed = ["op", "ref"]
        case "rename": self = .rename(ref: try ConfigRef.parse(text("ref")), newId: try text("newId")); allowed = ["op", "ref", "newId"]
        default: throw invalid()
        }
        guard Set(o.keys).isSubset(of: allowed) else { throw invalid(o["ref"] as? String) }
    }

    package var json: [String: Any] {
        func field(_ path: [String]) -> String { path.contains { $0.contains(".") } ? path.joined(separator: "/") : path.joined(separator: ".") }
        switch self {
        case let .set(ref, f, value):
            var o: [String: Any] = ["op": "set", "ref": ref.description, "value": value]
            if !f.isEmpty { o["field"] = field(f) }
            return o
        case let .unset(ref, f):
            var o: [String: Any] = ["op": "unset", "ref": ref.description]
            if !f.isEmpty { o["field"] = field(f) }
            return o
        case let .add(collection, id, value): return ["op": "add", "collection": collection, "id": id, "value": value]
        case .remove(let ref): return ["op": "remove", "ref": ref.description]
        case let .rename(ref, newId): return ["op": "rename", "ref": ref.description, "newId": newId]
        }
    }

    /// The reference a problem with this operation is reported at.
    package var ref: String {
        switch self {
        case .set(let r, _, _), .unset(let r, _), .remove(let r), .rename(let r, _): r.description
        case let .add(collection, id, _):
            // As the object would be named once added (`profile:com.x`, `macro:user:a`, `combo:p/double:square`).
            switch collection {
            case "profile", "macro", "wheel", "gesture": collection + ":" + id
            case _ where collection.hasPrefix("combo:"): collection + "/" + id
            case _ where collection.hasPrefix("wheel:"): collection + "/item:" + id
            default: collection + "/" + id
            }
        }
    }

    /// Applies the operation to `document`; `configuration` is what the document holds now (checked after the
    /// previous operation of the batch), against which references are resolved.
    package func apply(to document: inout ConfigDocument, configuration: Configuration) throws {
        let ref = self.ref
        func unsupported() -> ConfigProblem { .init(.unsupportedOp, rule: "op.target", ref: ref) }
        func exists() -> ConfigProblem { .init(.alreadyExists, rule: "op.unique", ref: ref) }
        func builtIn() -> ConfigProblem { .init(.builtIn, rule: "op.builtIn", ref: ref) }
        switch self {
        case let .set(target, field, value):
            if case .global = target, field.isEmpty { throw unsupported() }
            let path = try target.path(in: configuration) + field
            try Self.checkRoot(path, ref: ref)
            document.set(path, value)

        case let .unset(target, field):
            if case .global = target, field.isEmpty { throw unsupported() }
            let path = try target.path(in: configuration) + field
            try Self.checkRoot(path, ref: ref)
            // Back to the default: in a Profile, Global's value (the key goes); in Global, the built-in value.
            document.set(path, path.first == "apps" ? nil : ConfigDocument(.builtIn).value(at: path))

        case let .add(collection, id, value):
            let path: [String]
            switch collection {
            case "profile":
                guard id != ConfigRef.defaultProfile, id != "global" else { throw builtIn() }
                guard configuration.apps[id] == nil else { throw exists() }
                path = ["apps", id]
            case "macro":
                guard configuration.macros[id] == nil, configuration.sequences[id] == nil else { throw exists() }
                path = ["macros", id]
            case "wheel":
                guard configuration.wheels.specs[id] == nil else { throw exists() }
                path = ["wheels", id]
            case "gesture":
                guard let trigger = Bindings.Trigger(id) else { throw ConfigRef.badTrigger(id, in: ref) }
                guard configuration.input.gestures[trigger] == nil else { throw exists() }
                path = ["input", "gestures", trigger.key]
            case _ where collection.hasPrefix("combo:"):
                let profile = try ConfigRef.parse(collection.replacingOccurrences(of: "combo:", with: "profile:"))
                guard case .profile(let p) = profile else { throw ConfigProblem(.invalidRef, rule: "ref.grammar", ref: ref) }
                guard let trigger = Bindings.Trigger(id) else { throw ConfigRef.badTrigger(id, in: ref) }
                let base = try profile.path(in: configuration)
                guard configuration.effective(for: p == ConfigRef.defaultProfile ? nil : p).triggers[trigger] == nil else { throw exists() }
                path = base + ["triggers", trigger.key]
            case _ where collection.hasPrefix("wheel:"):
                let item = ConfigRef.wheelItem(wheel: String(collection.dropFirst(6)), slot: id)
                path = try item.path(in: configuration)
                guard document.value(at: path) == nil else { throw exists() }
            default:
                throw ConfigProblem(.invalidOp, rule: "op.collection", ref: ref, reason: L10n.t("app.configTransaction.collection.error", ["collection": collection]),
                                    next: L10n.t("app.configTransaction.collection.hint"), available: Self.collections)
            }
            document.set(path, value)

        case .remove(let target):
            switch target {
            case .profile(let p):
                if p == ConfigRef.defaultProfile { throw builtIn() }
                document.set(try target.path(in: configuration), nil)
            case .macro(let id):
                _ = try target.path(in: configuration)
                if Configuration.shipped.macros[id] != nil || Configuration.shipped.sequences[id] != nil { throw builtIn() }
                document.set(["macros", id], nil)
            case .wheel(let name):
                _ = try target.path(in: configuration)
                if name == Configuration.Wheels.main { throw builtIn() }
                document.set(["wheels", name], nil)
            case .wheelItem:
                document.set(try target.path(in: configuration), nil)
            case let .combo(p, trigger):
                let path = try target.path(in: configuration)
                document.set(path, nil)
                // A combo the defaults (or, in a Profile, Global) still give is switched off instead.
                if Self.stillThere(document, p == ConfigRef.defaultProfile ? nil : p, trigger, gesture: false) {
                    document.set(path, Configuration.Action.none.rawValue)
                }
            case .gesture(let trigger):
                let path = try target.path(in: configuration)
                document.set(path, nil)
                if Self.stillThere(document, nil, trigger, gesture: true) { document.set(path, Configuration.Action.none.rawValue) }
            default: throw unsupported()
            }

        case let .rename(target, newId):
            switch target {
            case .profile(let p):
                if p == ConfigRef.defaultProfile { throw builtIn() }
                let from = try target.path(in: configuration)
                guard configuration.apps[newId] == nil, newId != ConfigRef.defaultProfile else { throw exists() }
                document.set(["apps", newId], document.value(at: from) ?? [String: Any]())
                document.set(from, nil)
            case .macro(let id):
                _ = try target.path(in: configuration)
                if Configuration.shipped.macros[id] != nil || Configuration.shipped.sequences[id] != nil { throw builtIn() }
                guard configuration.macros[newId] == nil, configuration.sequences[newId] == nil else { throw exists() }
                let value = document.value(at: ["macros", id])
                document.set(["macros", id], nil)
                // Bindings name a macro by its id: they follow it.
                document.root = Self.replacing(id, with: newId, in: document.root) as? [String: Any] ?? document.root
                document.set(["macros", newId], value)
            case .wheel:
                throw ConfigProblem(.wheelRename, rule: "op.wheelRename", ref: ref)
            case let .combo(p, trigger):
                let from = try target.path(in: configuration)
                guard let next = Bindings.Trigger(newId) else { throw ConfigRef.badTrigger(newId, in: newId) }
                guard configuration.effective(for: p == ConfigRef.defaultProfile ? nil : p).triggers[next] == nil else { throw exists() }
                let value = document.value(at: from)
                try ConfigOp.remove(ref: .combo(profile: p, trigger: trigger)).apply(to: &document, configuration: configuration)
                document.set(Array(from.dropLast()) + [next.key], value)
            case .gesture(let trigger):
                let from = try target.path(in: configuration)
                guard let next = Bindings.Trigger(newId) else { throw ConfigRef.badTrigger(newId, in: newId) }
                guard configuration.input.gestures[next] == nil else { throw exists() }
                let value = document.value(at: from)
                try ConfigOp.remove(ref: .gesture(trigger)).apply(to: &document, configuration: configuration)
                document.set(Array(from.dropLast()) + [next.key], value)
            default: throw unsupported()
            }
        }
    }

    /// Operations never reach what belongs in `local.json`, or a key the file does not have.
    private static func checkRoot(_ path: [String], ref: String) throws {
        guard let first = path.first else { return }
        if Configuration.localKeys.contains(first) || first == "schemaVersion" { throw ConfigProblem(.readOnly, rule: "ref.readOnly", ref: ref) }
    }

    private static func stillThere(_ document: ConfigDocument, _ app: String?, _ trigger: String, gesture: Bool) -> Bool {
        guard let configuration = try? Configuration.validated(document.data), let key = Bindings.Trigger(trigger) else { return false }
        if gesture { return configuration.input.gestures[key] != nil }
        let triggers = configuration.effective(for: app).triggers
        return triggers[key].map { $0 != .none } ?? false
    }

    private static func replacing(_ old: String, with new: String, in value: Any) -> Any {
        switch value {
        case let text as String: return text == old ? new : text
        case let object as [String: Any]: return object.mapValues { replacing(old, with: new, in: $0) }
        case let list as [Any]: return list.map { replacing(old, with: new, in: $0) }
        default: return value
        }
    }
}
