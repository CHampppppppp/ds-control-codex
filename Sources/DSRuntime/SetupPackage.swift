import DSBase
import DSConfig
import Foundation
import PAL
import PlatformHost

/// CFG-SETUP · a whole Setup, or one app's Profile, as a package that carries the assets it uses.
///
/// A package is a folder (or the same folder as a zip file):
///
///     <name>.dscsetup/
///       manifest.json      {"dsControlPackage":1,"kind":"setup"|"profile"|"backup","name","app"?,"createdAt",
///                           "files":{"<path>":{"bytes":n,"sha256":"…"}}}
///       config.json        setup / backup: the shareable file (differences only, no Local)
///       profile.json       profile: one app's layer, the user macros and effects it uses, as a configuration fragment
///       assets/…           exactly the assets the configuration names (a backup: the whole assets folder)
///
/// Reading is strict: every file is listed with its size and SHA-256, nothing else may be there, no symbolic link,
/// no `..`, no absolute path, and the configuration goes through the same checks as `config.json` with the package's
/// own `assets/` as its asset folder. Local data (`local.json`: cards, memo folder, trigger travel calibration, handoff
/// host…), Workshop's working files, runtime state and the handoff passphrase are never in a package.
package enum SetupPackage {
    package enum Kind: String { case setup, profile, backup }
    package struct Failure: Error, Equatable, CustomStringConvertible {
        package let message: String
        package init(_ message: String) { self.message = message }
        package var description: String { message }
    }

    package static let version = 1
    package static let manifestName = "manifest.json"
    /// Principal (CFG-SETUP): a whole package is at most 64 MiB in at most 512 files. One Setup holds at most a few
    /// dozen 20-second voices (8 MB each at the worst format) and small coil and image files.
    package static let maxTotalBytes = 64 * 1024 * 1024
    package static let maxFiles = 512
    /// Principal: the five newest backups are kept.
    package static let keptBackups = 5
    package static let stagingName = ".setup-staging", backupsName = "setup-backups"

    package static func main(_ kind: Kind) -> String { kind == .profile ? "profile.json" : "config.json" }

    // MARK: What a configuration refers to

    /// Every string in a JSON value that names an asset (`assets/…`).
    package static func assetPaths(in value: Any) -> Set<String> {
        if let text = value as? String { return text.hasPrefix("assets/") ? [text] : [] }
        if let object = value as? [String: Any] { return object.values.reduce(into: []) { $0.formUnion(assetPaths(in: $1)) } }
        if let array = value as? [Any] { return array.reduce(into: []) { $0.formUnion(assetPaths(in: $1)) } }
        return []
    }
    /// Replaces every string equal to a key of `map` (references, never object keys).
    package static func renaming(_ value: Any, _ map: [String: String]) -> Any {
        if map.isEmpty { return value }
        if let text = value as? String { return map[text] ?? text }
        if let object = value as? [String: Any] { return object.mapValues { renaming($0, map) } }
        if let array = value as? [Any] { return array.map { renaming($0, map) } }
        return value
    }
    package static func json(_ value: Any) throws -> Data {
        try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .prettyPrinted])
    }
    package static func same(_ a: Any?, _ b: Any?) -> Bool {
        guard let a, let b else { return a == nil && b == nil }
        let wrap = { (v: Any) in try? JSONSerialization.data(withJSONObject: ["v": v], options: .sortedKeys) }
        return wrap(a) == wrap(b)
    }
    /// The shareable object: differences only, without what belongs in `local.json`.
    package static func shareable(_ configuration: Configuration) -> [String: Any] {
        var root = configuration.object(differencesOnly: true)
        for key in Configuration.localKeys { root[key] = nil }
        return root
    }

    /// One app's Profile as a configuration fragment: its layer, the user macros and key bindings it uses, and its
    /// entries in the Global blocks keyed by app (`triggerEffects.apps`, `haptics.appBindings`, `handBack`) with the library entries they name.
    package static func profileFragment(_ configuration: Configuration, app: String) throws -> [String: Any] {
        let root = shareable(configuration)
        var fragment: [String: Any] = ["schemaVersion": 1]
        if let layer = (root["apps"] as? [String: Any])?[app] { fragment["apps"] = [app: layer] }
        if let value = (root["handBack"] as? [String: Any])?[app] { fragment["handBack"] = [app: value] }
        for (key, value) in root where !["apps", "handBack", "schemaVersion", "macros"].contains(key) {
            guard let block = value as? [String: Any], let entry = (block[appTable(key)] as? [String: Any])?[app] else { continue }
            var part: [String: Any] = [appTable(key): [app: entry]]
            var named = strings(in: entry), before = 0
            while named.count != before {   // a cue names its material: what an entry names is carried too
                before = named.count
                for (table, items) in block where table != appTable(key) {
                    guard let items = items as? [String: Any] else { continue }
                    let used = items.filter { named.contains($0.key) }
                    if !used.isEmpty { part[table] = used; named.formUnion(strings(in: used)) }
                }
            }
            fragment[key] = part
        }
        guard fragment.count > 1 else { throw Failure(L10n.t("app.setupPackage.noProfile.error")) }
        let used = strings(in: fragment).filter { $0.hasPrefix("user:") || $0.hasPrefix("binding:") }
        let macros = (root["macros"] as? [String: Any] ?? [:]).filter { used.contains($0.key) }
        if !macros.isEmpty { fragment["macros"] = macros }
        return fragment
    }
    /// The table of a block that is keyed by App.
    package static func appTable(_ block: String) -> String { block == "haptics" ? "appBindings" : "apps" }
    package static func strings(in value: Any) -> Set<String> {
        if let text = value as? String { return [text] }
        if let object = value as? [String: Any] { return object.values.reduce(into: []) { $0.formUnion(strings(in: $1)) } }
        if let array = value as? [Any] { return array.reduce(into: []) { $0.formUnion(strings(in: $1)) } }
        return []
    }

    // MARK: Files

    package static func sha256(_ data: Data) -> String { SHA256.hex(data) }

    /// A file under `root` named by a relative path: no link in any segment, a regular file of this user.
    package static func readFile(_ root: URL, _ path: String, max: Int = maxTotalBytes) throws -> Data {
        var url = root
        let segments = path.split(separator: "/").map(String.init)
        for (index, segment) in segments.enumerated() {
            url.appendPathComponent(segment)
            guard let found = try? Files.facts(url.path) else { throw Failure(L10n.t("app.setupPackage.fileMissing.error", ["path": path])) }
            guard found.kind != .link else { throw Failure(L10n.t("app.setupPackage.link.error", ["path": path])) }
            if index == segments.count - 1 {
                guard found.kind == .file, found.ownedByThisUser else { throw Failure(L10n.t("app.setupPackage.notFile.error", ["path": path])) }
                guard Int(found.size) <= max else { throw Failure(L10n.t("app.setupPackage.fileTooLarge.error", ["path": path])) }
            } else if found.kind != .folder { throw Failure(L10n.t("app.setupPackage.notFolderAt.error", ["path": path])) }
        }
        guard let data = try? Data(contentsOf: url), data.count <= max else { throw Failure(L10n.t("app.setupPackage.unreadable.error", ["path": path])) }
        return data
    }
    package static func checkPath(_ path: String) throws {
        if path == manifestName || path == "config.json" || path == "profile.json" { return }
        do { try Assets.checkText(path) } catch { throw Failure(L10n.t("app.setupPackage.path.error", ["path": path, "error": error])) }
    }
    /// Every regular file under `root` (relative path → size). Any link, device, socket… rejects the whole tree.
    package static func scan(_ root: URL) throws -> [String: Int] {
        var files: [String: Int] = [:], total = 0
        func walk(_ url: URL, _ prefix: String, depth: Int) throws {
            guard depth <= 16 else { throw Failure(L10n.t("app.setupPackage.tooDeep.error")) }
            let names = try FileManager.default.contentsOfDirectory(atPath: url.path)
            for name in names.sorted() {
                let child = url.appendingPathComponent(name), path = prefix + name
                guard let found = try? Files.facts(child.path) else { throw Failure(L10n.t("app.setupPackage.unreadable.error", ["path": path])) }
                switch found.kind {
                case .folder: try walk(child, path + "/", depth: depth + 1)
                case .file:
                    files[path] = Int(found.size); total += Int(found.size)
                    guard files.count <= maxFiles else { throw Failure(L10n.t("app.setupPackage.tooManyFiles.error", ["max": maxFiles])) }
                    guard total <= maxTotalBytes else { throw Failure(L10n.t("app.setupPackage.tooBig.error", ["size": maxTotalBytes / 1024 / 1024])) }
                case .link: throw Failure(L10n.t("app.setupPackage.link.error", ["path": path]))
                case .other: throw Failure(L10n.t("app.setupPackage.notFile.error", ["path": path]))
                }
            }
        }
        guard (try? Files.facts(root.path))?.kind == .folder else { throw Failure(L10n.t("app.setupPackage.notFolder.error")) }
        try walk(root, "", depth: 0)
        return files
    }

    // MARK: Manifest

    package struct Manifest {
        package var kind: Kind
        package var name: String
        package var app: String?
        package var createdAt: String
        package var files: [String: (bytes: Int, sha256: String)]
        package var object: [String: Any] {
            var root: [String: Any] = ["dsControlPackage": SetupPackage.version, "kind": kind.rawValue, "name": name, "createdAt": createdAt,
                                       "files": files.mapValues { ["bytes": $0.bytes, "sha256": $0.sha256] }]
            if let app { root["app"] = app }
            return root
        }
        package init(kind: Kind, name: String, app: String?, createdAt: String, files: [String: (bytes: Int, sha256: String)]) {
            self.kind = kind; self.name = name; self.app = app; self.createdAt = createdAt; self.files = files
        }
        package init(_ data: Data) throws {
            guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Failure(L10n.t("app.setupPackage.manifest.shape.error")) }
            guard Set(root.keys).isSubset(of: ["dsControlPackage", "kind", "name", "app", "createdAt", "files"]) else { throw Failure(L10n.t("app.setupPackage.manifest.unknownKey.error")) }
            guard (root["dsControlPackage"] as? NSNumber)?.intValue == SetupPackage.version else { throw Failure(L10n.t("app.setupPackage.manifest.version.error")) }
            guard let kind = (root["kind"] as? String).flatMap(Kind.init(rawValue:)) else { throw Failure(L10n.t("app.setupPackage.manifest.kind.error")) }
            guard let name = root["name"] as? String, (1...128).contains(name.count) else { throw Failure(L10n.t("app.setupPackage.manifest.name.error")) }
            let app = root["app"] as? String
            guard (kind == .profile) == (app != nil) else { throw Failure(L10n.t("app.setupPackage.manifest.app.error")) }
            guard let entries = root["files"] as? [String: Any] else { throw Failure(L10n.t("app.setupPackage.manifest.files.error")) }
            var files: [String: (bytes: Int, sha256: String)] = [:]
            for (path, value) in entries {
                guard let entry = value as? [String: Any], Set(entry.keys) == ["bytes", "sha256"],
                      let bytes = (entry["bytes"] as? NSNumber)?.intValue, bytes >= 0,
                      let hash = entry["sha256"] as? String, hash.count == 64 else { throw Failure(L10n.t("app.setupPackage.manifest.entry.error", ["path": path])) }
                try SetupPackage.checkPath(path)
                files[path] = (bytes, hash)
            }
            self.init(kind: kind, name: name, app: app, createdAt: root["createdAt"] as? String ?? "", files: files)
        }
    }
    package static func now() -> String { ISO8601DateFormatter().string(from: AppEngine.clock.wallNow) }

    // MARK: Writing

    /// Writes a package folder at `folder` (which must not exist yet): the main file and the named assets read from
    /// `root`, then the manifest. Another folder name is used while writing, so a failure leaves nothing behind.
    @discardableResult
    package static func write(kind: Kind, name: String, app: String?, main: Data, assets: Set<String>, from root: URL, to folder: URL,
                      wholeAssets: Bool = false) throws -> Manifest {
        guard !FileManager.default.fileExists(atPath: folder.path) else { throw Failure(L10n.t("app.setupPackage.folderExists.error", ["name": folder.lastPathComponent])) }
        let partial = folder.deletingLastPathComponent().appendingPathComponent(".\(folder.lastPathComponent).\(UUID().uuidString).partial")
        try Files.makePrivateFolder(partial.path)
        do {
            var files: [String: (bytes: Int, sha256: String)] = [:]
            func put(_ path: String, _ data: Data) throws {
                let url = partial.appendingPathComponent(path)
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: url, options: .withoutOverwriting)
                files[path] = (data.count, sha256(data))
            }
            try put(Self.main(kind), main)
            var names = assets
            if wholeAssets, FileManager.default.fileExists(atPath: root.appendingPathComponent("assets").path) {
                names = Set(try scan(root.appendingPathComponent("assets")).keys.map { "assets/" + $0 })
            }
            var total = main.count
            for path in names.sorted() {
                try checkPath(path)
                let data = try readFile(root, path)
                total += data.count
                guard total <= maxTotalBytes, files.count < maxFiles else { throw Failure(L10n.t("app.setupPackage.assetsTooBig.error", ["size": maxTotalBytes / 1024 / 1024, "count": maxFiles])) }
                try put(path, data)
            }
            let manifest = Manifest(kind: kind, name: name, app: app, createdAt: now(), files: files)
            try json(manifest.object).write(to: partial.appendingPathComponent(manifestName))
            guard Files.replace(folder.path, with: partial.path) else { throw Failure(L10n.t("app.setupPackage.write.error")) }
            return manifest
        } catch {
            try? FileManager.default.removeItem(at: partial)
            throw error
        }
    }
    /// The package folder `folder` as a zip at `file` (written beside it, then renamed over it).
    package static func zip(_ folder: URL, to file: URL) throws {
        let partial = file.deletingLastPathComponent().appendingPathComponent(".\(file.lastPathComponent).\(UUID().uuidString).partial.zip")
        defer { try? FileManager.default.removeItem(at: partial) }
        do { try PlatformHost.archive.pack(folder: folder.path, into: partial.path) } catch { throw Failure(L10n.t("app.setupPackage.zip.failed.error")) }
        guard Files.replace(file.path, with: partial.path) else { throw Failure(L10n.t("app.setupPackage.write.error")) }
    }

    // MARK: Reading

    /// The entries of a zip file, read from its central directory before anything is unpacked: a name that is absolute,
    /// has `..` or a backslash, a symbolic link, or too much content rejects the whole file.
    package static func checkZip(_ data: Data) throws {
        // XP-116: the check itself is PAL's `ZipDirectory` (shared with Windows); the words stay here.
        do { try ZipDirectory.check(data, maxEntries: maxFiles * 2 + 64, maxTotalBytes: maxTotalBytes) } catch let problem as ZipDirectory.Problem {
            switch problem {
            case .notZip: throw Failure(L10n.t("app.setupPackage.zip.notZip.error"))
            case .directoryOrCount: throw Failure(L10n.t("app.setupPackage.zip.directoryOrCount.error"))
            case .directory: throw Failure(L10n.t("app.setupPackage.zip.directory.error"))
            case .name: throw Failure(L10n.t("app.setupPackage.zip.name.error"))
            case .path(let name): throw Failure(L10n.t("app.setupPackage.zip.path.error", ["name": name]))
            case .link(let name): throw Failure(L10n.t("app.setupPackage.zip.link.error", ["name": name]))
            case .entryTooBig: throw Failure(L10n.t("app.setupPackage.zip.tooBig.error"))
            case .totalTooBig: throw Failure(L10n.t("app.setupPackage.tooBig.error", ["size": maxTotalBytes / 1024 / 1024]))
            }
        }
    }

    /// Copies or unpacks `source` (a package folder or zip) into `staging` and checks it against its manifest.
    /// Returns the package folder inside `staging` and its manifest.
    package static func stage(_ source: URL, into staging: URL) throws -> (URL, Manifest) {
        guard let found = try? Files.facts(source.path) else { throw Failure(L10n.t("app.setupPackage.sourceMissing.error")) }
        let target = staging.appendingPathComponent("package")
        switch found.kind {
        case .folder:
            _ = try scan(source)   // links and size before copying anything
            try FileManager.default.copyItem(at: source, to: target)
        case .file:
            guard Int(found.size) <= maxTotalBytes + 16 * 1024 * 1024, let data = try? Data(contentsOf: source) else { throw Failure(L10n.t("app.setupPackage.zip.unreadable.error")) }
            try checkZip(data)
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
            do { try PlatformHost.archive.unpack(source.path, into: target.path) } catch { throw Failure(L10n.t("app.setupPackage.zip.failed.error")) }
        case .link: throw Failure(L10n.t("app.setupPackage.sourceLink.error"))
        case .other: throw Failure(L10n.t("app.setupPackage.sourceKind.error"))
        }
        // Finder's own leftovers are not part of anything.
        for junk in ["__MACOSX", ".DS_Store"] { try? FileManager.default.removeItem(at: target.appendingPathComponent(junk)) }
        var root = target
        if !FileManager.default.fileExists(atPath: target.appendingPathComponent(manifestName).path),
           let inner = try? FileManager.default.contentsOfDirectory(atPath: target.path), inner.count == 1 {
            root = target.appendingPathComponent(inner[0])   // zipped with its folder
            try? FileManager.default.removeItem(at: root.appendingPathComponent(".DS_Store"))
        }
        let files = try scan(root)
        let manifest = try Manifest(try readFile(root, manifestName, max: 1024 * 1024))
        var listed = Set(manifest.files.keys); listed.insert(manifestName)
        if let extra = Set(files.keys).subtracting(listed).sorted().first { throw Failure(L10n.t("app.setupPackage.unlisted.error", ["path": extra])) }
        if let missing = listed.subtracting(files.keys).sorted().first { throw Failure(L10n.t("app.setupPackage.listedMissing.error", ["path": missing])) }
        for (path, entry) in manifest.files {
            let data = try readFile(root, path)
            guard data.count == entry.bytes, sha256(data) == entry.sha256 else { throw Failure(L10n.t("app.setupPackage.mismatch.error", ["path": path])) }
        }
        guard manifest.files[main(manifest.kind)] != nil else { throw Failure(L10n.t("app.setupPackage.mainMissing.error", ["file": main(manifest.kind)])) }
        if manifest.kind != .backup, let other = manifest.files.keys.first(where: { $0 != main(manifest.kind) && !$0.hasPrefix("assets/") }) {
            throw Failure(L10n.t("app.setupPackage.unknownFile.error", ["path": other]))
        }
        return (root, manifest)
    }

    /// Checks `body` with `root` as the asset folder: the configuration's parsers read `Assets.shared`. Runs on the
    /// main queue while the store is idle, so nothing else reads assets meanwhile.
    package static func validating<T>(_ root: URL, _ body: () throws -> T) rethrows -> T {
        let saved = Assets.shared
        Assets.shared = Assets(root: root)
        defer { Assets.shared = saved }
        return try body()
    }
    package static func configuration(_ data: Data, assets root: URL) throws -> Configuration {
        do { return try validating(root) { try Configuration.validated(data) } }
        catch {
            let fields = Configuration.fieldErrors(error)
            if let first = fields.first { throw Failure(L10n.t("app.setupPackage.config.field.error", ["path": first["path"] ?? "$", "message": first["message"] ?? ""])) }
            throw Failure(L10n.t("app.setupPackage.config.error", ["error": error]))
        }
    }
}
