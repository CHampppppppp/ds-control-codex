import Foundation

/// AC-SAFE (design 5): the warnings. None of them refuses anything; the shipped configuration has none (tested).
extension WarningRule {
    static func warning(_ name: String, ref: String?, path: String? = nil, _ values: [String: Any]) -> ConfigProblem {
        ConfigProblem(.warning, rule: "warning." + name, ref: ref, path: path,
                      reason: L10n.of("app.configWarning", name + ".status", values), next: L10n.of("app.configWarning", name + ".hint", values))
    }

    /// 技能轮格子空着: a wheel the user has started filling still has empty places (a wheel with nothing in it at all is
    /// one not used yet, and says nothing).
    package static let wheelEmpty = WarningRule("warning.wheelEmpty") { c in
        c.wheels.specs.keys.sorted().compactMap { name in
            let spec = c.wheels.specs[name]!, cells = name == Configuration.Wheels.main ? c.wheel : spec.cells
            guard !cells.isEmpty else { return nil }
            let empty = spec.places.filter { cells[$0] == nil }
            guard let first = empty.first else { return nil }
            return warning("wheelEmpty", ref: "wheel:\(name)/item:\(first.rawValue)", path: name == Configuration.Wheels.main ? "wheel" : "wheels.\(name).cells",
                           ["wheel": spec.title ?? name, "count": empty.count])
        }
    }

    /// 宏没被任何键引用: a user macro (`user:…`) that no key, combo, gesture or wheel droplet in any Profile names.
    package static let macroUnused = WarningRule("warning.macroUnused") { c in
        var root = c.fileObject
        let macros = root["macros"] as? [String: Any] ?? [:]
        root["macros"] = nil
        let used = Configuration.strings(in: root)
        return macros.keys.filter { $0.hasPrefix("user:") && !used.contains($0) }.sorted()
            .map { warning("macroUnused", ref: "macro:" + $0, path: "macros." + $0, ["macro": String($0.dropFirst(5))]) }
    }

    /// XP-104 撞键: a macro that holds both Primary and Control. On macOS they are ⌘ and ⌃; on Windows both are Ctrl, so
    /// the macro sends one key fewer there than it says (design.md §4.2). Reported, not refused: the file is the same
    /// file on both systems.
    package static let keysCollide = WarningRule("warning.keysCollide") { c in
        c.macros.keys.sorted().filter { c.macros[$0]!.collidesOnWindows }.map { id in
            warning("keysCollide", ref: "macro:" + id, path: "macros." + id, ["macro": id.hasPrefix("user:") ? String(id.dropFirst(5)) : id])
        }
    }

    /// 某个绑定被遮住: a binding on the whole touchpad that can never fire, because smaller regions with the same kind
    /// of press cover all four quarters (the runtime picks the smallest region touched). Only when it differs from what
    /// ships: the shipped 单击触控板 is covered by its two halves on purpose, and an unchanged copy warns nobody.
    package static let shadowed = WarningRule("warning.shadowed") { c in
        let shipped = Configuration.shipped
        return ([(nil, c)] + c.apps.keys.sorted().map { ($0 as String?, c.apps[$0]!) }).flatMap { id, profile -> [ConfigProblem] in
            let bindings = profile.bindings, reference = Set((id.map { shipped.apps[$0] ?? shipped } ?? shipped).bindings.map { $0.path + "=" + $0.effect })
            return bindings.filter { $0.trigger.inputs == ["touchpad"] && $0.effect != Configuration.Action.none.rawValue }.compactMap { whole in
                let covered = bindings.filter { $0.trigger.gesture == whole.trigger.gesture && $0.trigger.inputs.count == 1 && $0.trigger.inputs[0] != "touchpad" }
                    .reduce(into: Set<Int>()) { $0.formUnion(Bindings.touch[$1.trigger.inputs[0]] ?? []) }
                guard covered == [1, 2, 3, 4], !reference.contains(whole.path + "=" + whole.effect) else { return nil }
                let profileRef = "profile:" + (id ?? "default")
                let ref = whole.path.hasPrefix("base.") ? profileRef + "/slot:" + whole.path.dropFirst(5)
                    : whole.path.hasPrefix("triggers.") ? "combo:" + (id ?? "default") + "/" + whole.path.dropFirst(9) : nil
                return warning("shadowed", ref: ref, path: (id.map { "apps.\($0)." } ?? "") + whole.path, ["binding": whole.trigger.label])
            }
        }
    }

    /// 素材被换过: an asset the configuration names whose bytes differ from when a commit last accepted it. Changing a
    /// file in `assets/` under the same name is a legal hand edit (it passed the same checks), so it is only reported.
    package static let assetChanged = WarningRule("warning.assetChanged", newOnly: false) { c in
        AssetHashes.shared.changed(in: c).map { warning("assetChanged", ref: "asset:" + $0, path: nil, ["path": $0]) }
    }
}

extension Configuration {
    /// Every string anywhere in a JSON value.
    static func strings(in value: Any) -> Set<String> {
        if let text = value as? String { return [text] }
        if let list = value as? [Any] { return list.reduce(into: []) { $0.formUnion(strings(in: $1)) } }
        if let object = value as? [String: Any] { return object.values.reduce(into: []) { $0.formUnion(strings(in: $1)) } }
        return []
    }
}

/// AC-SAFE: the SHA-256 of each asset as the last accepted commit saw it, in `history/assets.json` (`{path: sha256}`).
/// `remember` after a commit (any actor) records the assets the configuration names; `changed` lists those whose
/// bytes differ now. An asset never recorded is not reported (first seen is trusted, as a hand-added file is legal).
package final class AssetHashes {
    package static var shared = AssetHashes(file: nil)
    package let file: URL?
    private let lock = NSLock()
    private var recorded: [String: String]
    package init(file: URL?) {
        self.file = file
        recorded = file.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: String] } ?? [:]
    }
    package var all: [String: String] { lock.lock(); defer { lock.unlock() }; return recorded }
    package func changed(in configuration: Configuration, assets: Assets = .shared) -> [String] {
        let known = all
        return Configuration.assetPaths(in: configuration.fileObject).sorted().filter { path in
            guard let old = known[path], let now = assets.sha256(path) else { return false }
            return old != now
        }
    }
    /// Records the assets `configuration` names as they are now (and forgets the ones it no longer names).
    package func remember(_ configuration: Configuration, assets: Assets = .shared) {
        var next: [String: String] = [:]
        for path in Configuration.assetPaths(in: configuration.fileObject) { next[path] = assets.sha256(path) }
        lock.lock(); let same = next == recorded; recorded = next; lock.unlock()
        guard !same, let file else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONSerialization.data(withJSONObject: next, options: [.sortedKeys]) { try? data.write(to: file, options: .atomic) }
    }
}
