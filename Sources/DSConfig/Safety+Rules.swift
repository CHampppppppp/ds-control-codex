import DSBase
import Foundation

/// AC-SAFE (design 5): the hard rules added to `SafetyRules.all` after `safety.lockout`.
extension SafetyRule {
    /// 退路手势按得出来. Desktop on / off and the stick lock each keep at least one gesture that can be completed. Holds
    /// of a group are judged in front of every input owner (`InputCoordinator+Gestures`), except that while a skill
    /// wheel is open the sticks are the wheel's: a gesture that pushes a stick to the edge never completes when
    /// something opens a wheel on a part of its own inputs (the wheel opens first and takes the stick). Other ways a
    /// combo could swallow a gesture (the same kind of gesture on overlapping inputs) the conflict checker refuses.
    /// System gestures are Global only and every app's Profile carries the same ones, so Global decides for all.
    package static let reachable = SafetyRule("safety.reachable") { configuration in
        let gestures = configuration.input.gestures
        let openers = gestures.compactMap { trigger, action -> Set<String>? in
            if case .system_wheel = action { return Set(trigger.inputs + trigger.prefix) } else { return nil }
        }
        for action in [Configuration.Action.system_desktop, .system_sticks] {
            let bound = gestures.filter { $0.value == action }.map(\.key)
            guard !bound.isEmpty else { continue }   // none at all: `safety.lockout`
            let reachable = bound.filter { trigger in
                let inputs = Set(trigger.inputs + trigger.prefix)
                return !(inputs.contains(where: Bindings.edges.contains) && openers.contains { $0.isSubset(of: inputs) })
            }
            if reachable.isEmpty {
                let names = bound.map(\.label).sorted().joined(separator: L10n.t("app.list.itemSeparator.name"))
                throw Configuration.Invalid("input.gestures", L10n.t(action == .system_desktop ? "app.config.safety.reachable.desktop.error"
                                                                     : "app.config.safety.reachable.sticks.error", ["gestures": names]),
                                            rule: "safety.reachable")
            }
        }
    }

    /// 引用的素材存在. Every `assets/…` the configuration names (Global and every Profile) is checked again when the
    /// configuration is committed: there, a regular file of this user, of a kind its extension allows, within the
    /// kind's size. Reading a file checks this too, but a candidate built in memory (the page, a reset, an import) or
    /// an asset deleted since must not slip through. A changed asset of the same name is a warning (`asset.changed`).
    package static let assets = SafetyRule("safety.assets") { configuration in
        for path in Configuration.assetPaths(in: configuration.fileObject).sorted() {
            do { try Assets.shared.check(path) } catch let failure as Assets.Failure {
                throw Configuration.Invalid("assets", L10n.t("app.config.safety.assets.error", ["path": path, "why": failure.description]),
                                            rule: "safety.assets")
            }
        }
    }
}

extension Configuration {
    /// Every string in a JSON value that names an asset (`assets/…`).
    package static func assetPaths(in value: Any) -> Set<String> {
        if let text = value as? String { return text.hasPrefix("assets/") ? [text] : [] }
        if let list = value as? [Any] { return list.reduce(into: []) { $0.formUnion(assetPaths(in: $1)) } }
        if let object = value as? [String: Any] { return object.values.reduce(into: []) { $0.formUnion(assetPaths(in: $1)) } }
        return []
    }
}

extension Assets {
    /// The kinds an extension may be (`wav` is a voice or a waveform).
    package static func kinds(of path: String) -> [Kind] {
        let ext = (path as NSString).pathExtension.lowercased()
        return [Kind.voice, .coil, .image].filter { $0.extensions.contains(ext) }
    }
    /// The largest file a kind may be.
    package static func maxBytes(_ kind: Kind, path: String) -> Int {
        switch kind {
        case .voice: voiceBytes
        case .coil: (path as NSString).pathExtension.lowercased() == "ahap" ? ahapBytes : voiceBytes
        case .image: imageBytes
        }
    }
    /// The file is there, of a kind its name allows, and not too large (lengths are checked when a file is read).
    package func check(_ path: String) throws {
        let kinds = Self.kinds(of: path)
        guard let kind = kinds.first else { try Self.checkText(path); throw Failure.kind }
        let url = try file(path, kind)
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? .max
        guard size <= kinds.map({ Self.maxBytes($0, path: path) }).max()! else { throw Failure.tooLarge }
    }
    /// SHA-256 of a file in `assets/`, nil when it cannot be read.
    package func sha256(_ path: String) -> String? {
        guard let kind = Self.kinds(of: path).first, let url = try? file(path, kind), let data = try? Data(contentsOf: url) else { return nil }
        return SHA256.hex(data)
    }
}
