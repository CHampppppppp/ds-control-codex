import DSBase
import DSConfig
import Foundation

/// CFG-SETUP · export, preview-then-import, backups and restore, next to the configuration file:
///
///     ~/.config/ds-pad/
///       config.json  local.json  assets/  workshop/
///       setup-backups/<yyyyMMdd-HHmmss>/   a package of kind `backup` (config.json + the whole assets folder)
///       .setup-staging/<uuid>/             one import being looked at; removed when it is done or dropped
///
/// An import is planned in full before anything changes: the package is unpacked and checked in staging, the new
/// configuration is built and checked against the new assets folder (a copy of the current one with the package's
/// assets laid in), and the page is shown what would change. Committing then (1) backs up the current Setup, (2) swaps
/// the new assets folder in (`Files.swap`), (3) writes the configuration through
/// `ConfigurationStore.replace` (validate, atomic rename, hot reload). If (3) fails the folders are swapped back, so a
/// failed import leaves the old Setup exactly as it was. `local.json` and `workshop/` are never touched.
package final class SetupImporter {
    /// One import ready to commit.
    package struct Plan {
        package let token: String
        package let kind: SetupPackage.Kind
        package let name: String
        package let candidate: Configuration
        package let staging: URL
        /// The assets folder after the import (in staging until it is swapped in).
        package let nextAssets: URL
        package let preview: [String: Any]
    }
    /// The folder `config.json`, `assets/` and the backups are in.
    package let root: () -> URL
    package let current: () -> Configuration
    /// Writes the configuration (production: `ConfigurationStore.replace`).
    package let replace: (Configuration, @escaping (Result<Configuration, Error>) -> Void) -> Void
    package private(set) var pending: Plan?
    package var clock: () -> Date = { AppEngine.clock.wallNow }

    package init(root: @escaping () -> URL, current: @escaping () -> Configuration,
         replace: @escaping (Configuration, @escaping (Result<Configuration, Error>) -> Void) -> Void) {
        self.root = root; self.current = current; self.replace = replace
    }

    private var assetsFolder: URL { root().appendingPathComponent("assets") }
    private var backupsFolder: URL { root().appendingPathComponent(SetupPackage.backupsName) }

    // MARK: Export

    /// The whole Setup (`app` nil) or one app's Profile, as a package folder at `folder`.
    package func export(app: String?, name: String, to folder: URL) throws {
        let configuration = current(), base = root()
        if let app {
            let fragment = try SetupPackage.profileFragment(configuration, app: app)
            try SetupPackage.write(kind: .profile, name: name, app: app, main: try SetupPackage.json(fragment),
                                   assets: SetupPackage.assetPaths(in: fragment), from: base, to: folder)
        } else {
            let object = SetupPackage.shareable(configuration)
            try SetupPackage.write(kind: .setup, name: name, app: nil, main: try SetupPackage.json(object),
                                   assets: SetupPackage.assetPaths(in: object), from: base, to: folder)
        }
    }
    /// The same as a zip file at `file`.
    package func exportZip(app: String?, name: String, to file: URL) throws {
        let scratch = try makeStaging()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let folder = scratch.appendingPathComponent("package")
        try export(app: app, name: name, to: folder)
        try SetupPackage.zip(folder, to: file)
    }

    // MARK: Plan

    /// Unpacks and checks a package (folder or zip), and plans its import. Replaces any plan not committed.
    package func open(_ source: URL) throws -> Plan {
        discard()
        let staging = try makeStaging()
        do {
            let (package, manifest) = try SetupPackage.stage(source, into: staging)
            guard manifest.kind != .backup else { throw SetupPackage.Failure(L10n.t("app.setupImport.isBackup.error")) }
            let plan = try self.plan(package, manifest, staging: staging)
            pending = plan
            return plan
        } catch { try? FileManager.default.removeItem(at: staging); throw error }
    }
    /// Plans going back to a backup (by its folder name).
    package func openBackup(_ id: String) throws -> Plan {
        discard()
        guard id.range(of: "^[0-9]{8}-[0-9]{6}(-[0-9]{1,3})?$", options: .regularExpression) != nil else { throw SetupPackage.Failure(L10n.t("app.setupImport.noBackup.error")) }
        let staging = try makeStaging()
        do {
            let (package, manifest) = try SetupPackage.stage(backupsFolder.appendingPathComponent(id), into: staging)
            guard manifest.kind == .backup else { throw SetupPackage.Failure(L10n.t("app.setupImport.notBackup.error")) }
            let plan = try self.plan(package, manifest, staging: staging, backup: id)
            pending = plan
            return plan
        } catch { try? FileManager.default.removeItem(at: staging); throw error }
    }
    package func discard() {
        if let pending { try? FileManager.default.removeItem(at: pending.staging) }
        pending = nil
    }

    private func plan(_ package: URL, _ manifest: SetupPackage.Manifest, staging: URL, backup: String? = nil) throws -> Plan {
        let existing = current(), before = SetupPackage.shareable(existing)
        let data = try SetupPackage.readFile(package, SetupPackage.main(manifest.kind), max: Configuration.maxBytes)
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw SetupPackage.Failure(L10n.t("app.setupImport.configShape.error")) }
        let carried = Set(manifest.files.keys.filter { $0.hasPrefix("assets/") })
        let named = SetupPackage.assetPaths(in: object)
        if let missing = named.subtracting(carried).sorted().first { throw SetupPackage.Failure(L10n.t("app.setupImport.assetMissing.error", ["path": missing])) }
        if manifest.kind != .backup, let extra = carried.subtracting(named).sorted().first { throw SetupPackage.Failure(L10n.t("app.setupImport.assetExtra.error", ["path": extra])) }
        // The package on its own: every check `config.json` gets, with the package's assets.
        _ = try SetupPackage.configuration(data, assets: package)
        for key in Configuration.localKeys where object[key] != nil { throw SetupPackage.Failure(L10n.t("app.setupImport.localData.error", ["key": key])) }

        let next = staging.appendingPathComponent("next"), nextAssets = next.appendingPathComponent("assets")
        try FileManager.default.createDirectory(at: next, withIntermediateDirectories: false)
        if manifest.kind != .backup, FileManager.default.fileExists(atPath: assetsFolder.path) {
            try FileManager.default.copyItem(at: assetsFolder, to: nextAssets)   // APFS clones it
        } else {
            try FileManager.default.createDirectory(at: nextAssets, withIntermediateDirectories: false)
        }
        func lay(_ from: String, _ to: String) throws {
            let target = next.appendingPathComponent(to)
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: target)
            try SetupPackage.readFile(package, from).write(to: target)
        }

        var preview: [String: Any] = ["token": UUID().uuidString, "kind": backup == nil ? manifest.kind.rawValue : "backup",
                                      "name": manifest.name, "createdAt": manifest.createdAt,
                                      "bytes": manifest.files.values.reduce(0) { $0 + $1.bytes }, "assets": carried.count]
        var after: [String: Any]
        if manifest.kind == .profile {
            let app = manifest.app!
            guard Set((object["apps"] as? [String: Any] ?? [:]).keys).isSubset(of: [app]) else { throw SetupPackage.Failure(L10n.t("app.setupImport.oneApp.error", ["app": app])) }
            var merge = ProfileMerge(into: before, root: root(), app: app)
            merge.packageData = { try? SetupPackage.readFile(package, $0) }
            after = try merge.apply(object, assets: carried)
            for (from, to) in merge.assetNames { try lay(from, to) }
            preview["app"] = app
            preview["replacesProfile"] = (before["apps"] as? [String: Any])?[app] != nil
            preview["renamed"] = merge.renamed.map { ["kind": $0.0, "from": $0.1, "to": $0.2] }
            preview["reused"] = merge.reused
        } else {
            after = object
            var replaced: [String] = []
            for path in carried.sorted() {
                let live = assetsFolder.deletingLastPathComponent().appendingPathComponent(path)
                if manifest.kind != .backup, let old = try? Data(contentsOf: live), old != (try? SetupPackage.readFile(package, path)) { replaced.append(path) }
                try lay(path, path)
            }
            preview["replacedAssets"] = replaced
        }
        // The configuration after the import, checked against the assets folder after the import.
        var candidate = try SetupPackage.configuration(try SetupPackage.json(after), assets: next)
        candidate.trash = existing.trash; candidate.editedAt = existing.editedAt   // Local stays this Mac's
        let changed = SetupPackage.shareable(candidate)
        preview["blocks"] = Set(before.keys).union(changed.keys).subtracting(["schemaVersion", "apps"])
            .filter { !SetupPackage.same(before[$0], changed[$0]) }.sorted()
        let oldApps = before["apps"] as? [String: Any] ?? [:], newApps = changed["apps"] as? [String: Any] ?? [:]
        preview["apps"] = ["added": newApps.keys.filter { oldApps[$0] == nil }.sorted(),
                           "changed": newApps.keys.filter { oldApps[$0] != nil && !SetupPackage.same(oldApps[$0], newApps[$0]) }.sorted(),
                           "removed": oldApps.keys.filter { newApps[$0] == nil }.sorted()]
        if let backup { preview["backup"] = backup }
        return Plan(token: preview["token"] as! String, kind: manifest.kind, name: manifest.name, candidate: candidate,
                    staging: staging, nextAssets: nextAssets, preview: preview)
    }

    // MARK: Commit

    /// Backs up, swaps the assets in, writes the configuration; on failure puts the old assets back.
    package func commit(_ token: String, completion: @escaping (Result<String, Error>) -> Void) {
        guard let plan = pending, plan.token == token else { completion(.failure(SetupPackage.Failure(L10n.t("app.setupImport.expired.error")))); return }
        pending = nil
        let backup: String
        do { backup = try makeBackup() } catch {
            try? FileManager.default.removeItem(at: plan.staging); completion(.failure(error)); return
        }
        let live = assetsFolder
        var swapped = false, created = false
        if FileManager.default.fileExists(atPath: live.path) {
            swapped = Files.swap(plan.nextAssets.path, live.path)
        } else {
            created = Files.replace(live.path, with: plan.nextAssets.path)
        }
        guard swapped || created else {
            try? FileManager.default.removeItem(at: plan.staging); removeBackup(backup)
            completion(.failure(SetupPackage.Failure(L10n.t("app.setupImport.assetsSwap.error")))); return
        }
        replace(plan.candidate) { [self] result in
            switch result {
            case .success:
                try? FileManager.default.removeItem(at: plan.staging)
                completion(.success(backup))
            case .failure(let error):
                if swapped { _ = Files.swap(plan.nextAssets.path, live.path) }
                if created { try? FileManager.default.removeItem(at: live) }
                try? FileManager.default.removeItem(at: plan.staging)
                removeBackup(backup)
                completion(.failure(error))
            }
        }
    }

    // MARK: Backups

    /// The current Setup (shareable configuration and the whole assets folder) as a new backup; keeps the newest five.
    @discardableResult package func makeBackup() throws -> String {
        try Files.makePrivateFolder(backupsFolder.path)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "yyyyMMdd-HHmmss"
        var id = formatter.string(from: clock()), n = 1
        while FileManager.default.fileExists(atPath: backupsFolder.appendingPathComponent(id).path) {
            n += 1; id = formatter.string(from: clock()) + "-\(n)"
        }
        do {
            try SetupPackage.write(kind: .backup, name: L10n.t("app.setupImport.backup.name", ["id": id]), app: nil, main: SetupPackage.json(SetupPackage.shareable(current())),
                                   assets: [], from: root(), to: backupsFolder.appendingPathComponent(id), wholeAssets: true)
        } catch let failure as SetupPackage.Failure { throw SetupPackage.Failure(L10n.t("app.setupImport.backupFailed.error", ["error": failure.message])) }
        for old in backups().dropFirst(SetupPackage.keptBackups) { removeBackup(old["id"] as! String) }
        return id
    }
    private func removeBackup(_ id: String) { try? FileManager.default.removeItem(at: backupsFolder.appendingPathComponent(id)) }
    /// Newest first: id, when, size.
    package func backups() -> [[String: Any]] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: backupsFolder.path)) ?? []
        return names.filter { $0.range(of: "^[0-9]{8}-[0-9]{6}(-[0-9]{1,3})?$", options: .regularExpression) != nil }
            .sorted { a, b in
                let order = { (id: String) in (String(id.prefix(15)), Int(id.dropFirst(16)) ?? 1) }
                let x = order(a), y = order(b)
                return x.0 != y.0 ? x.0 > y.0 : x.1 > y.1
            }
            .compactMap { id in
                let folder = backupsFolder.appendingPathComponent(id)
                guard let data = try? SetupPackage.readFile(folder, SetupPackage.manifestName, max: 1024 * 1024),
                      let manifest = try? SetupPackage.Manifest(data) else { return ["id": id, "createdAt": "", "bytes": 0, "assets": 0] }
                return ["id": id, "createdAt": manifest.createdAt, "bytes": manifest.files.values.reduce(0) { $0 + $1.bytes },
                        "assets": manifest.files.keys.filter { $0.hasPrefix("assets/") }.count]
            }
    }

    private func makeStaging() throws -> URL {
        let base = root().appendingPathComponent(SetupPackage.stagingName)
        try Files.makePrivateFolder(base.path)
        // Left over from a run that ended mid-way (only one plan exists at a time).
        if pending == nil, let names = try? FileManager.default.contentsOfDirectory(atPath: base.path) {
            for name in names { try? FileManager.default.removeItem(at: base.appendingPathComponent(name)) }
        }
        let folder = base.appendingPathComponent(UUID().uuidString)
        try Files.makePrivateFolder(folder.path)
        return folder
    }
}

/// CFG-SETUP · one app's Profile laid into the current Setup. The app's own entries are replaced; a user macro, key
/// binding, library entry or asset of the same name with different content is renamed (`name-2`, `binding:<next free>`,
/// `assets/…/name-2.wav`), and every reference in the Profile follows. Same name and same content is reused.
package struct ProfileMerge {
    package var into: [String: Any]
    package let root: URL
    package let app: String
    package private(set) var renamed: [(String, String, String)] = []
    package private(set) var reused: [String] = []
    /// Package path → path in the new assets folder.
    package private(set) var assetNames: [String: String] = [:]

    package init(into: [String: Any], root: URL, app: String) { self.into = into; self.root = root; self.app = app }

    package mutating func apply(_ fragment: [String: Any], assets: Set<String>) throws -> [String: Any] {
        var fragment = fragment
        // Assets.
        var taken = Set<String>(), map: [String: String] = [:]
        for path in assets.sorted() {
            var target = path, n = 1
            while true {
                let live = root.appendingPathComponent(target)
                if taken.contains(target) { n += 1; target = Self.numbered(path, n); continue }
                guard let existing = try? Data(contentsOf: live) else { break }
                if existing == packageData(path) { reused.append(path); break }
                n += 1; target = Self.numbered(path, n)
            }
            taken.insert(target); assetNames[path] = target
            if target != path { map[path] = target; renamed.append(("asset", path, target)) }
        }
        fragment = SetupPackage.renaming(fragment, map) as! [String: Any]

        // Macros: user:<name> and binding:<n>.
        var macros = into["macros"] as? [String: Any] ?? [:]
        var macroMap: [String: String] = [:]
        for (id, value) in (fragment["macros"] as? [String: Any] ?? [:]).sorted(by: { $0.key < $1.key }) {
            var target = id
            if let existing = macros[target], !SetupPackage.same(existing, value) {
                if id.hasPrefix("binding:") {
                    guard let free = (1...256).first(where: { macros["binding:\($0)"] == nil || SetupPackage.same(macros["binding:\($0)"], value) }) else { throw SetupPackage.Failure(L10n.t("app.setupImport.bindingsFull.error")) }
                    target = "binding:\(free)"
                } else {
                    let name = String(id.dropFirst("user:".count))
                    var n = 2
                    while let other = macros["user:" + Self.suffixed(name, n, limit: 40)], !SetupPackage.same(other, value) { n += 1 }
                    target = "user:" + Self.suffixed(name, n, limit: 40)
                }
                macroMap[id] = target; renamed.append(("macro", id, target))
            } else if macros[target] != nil { reused.append(id) }
            macros[target] = value
        }
        if !macros.isEmpty { into["macros"] = macros }

        // The app's layer.
        var apps = into["apps"] as? [String: Any] ?? [:]
        apps[app] = (fragment["apps"] as? [String: Any])?[app].map { SetupPackage.renaming($0, macroMap) }
        into["apps"] = apps.isEmpty ? nil : apps
        var handBack = into["handBack"] as? [String: Any] ?? [:]
        handBack[app] = (fragment["handBack"] as? [String: Any])?[app]
        into["handBack"] = handBack.isEmpty ? nil : handBack

        // Blocks keyed by app (`triggerEffects.apps`) and the library entries they name.
        for (key, value) in into where !["apps", "handBack", "macros", "schemaVersion"].contains(key) {
            guard var block = value as? [String: Any], var table = block[SetupPackage.appTable(key)] as? [String: Any], table[app] != nil else { continue }
            table[app] = nil; block[SetupPackage.appTable(key)] = table.isEmpty ? nil : table
            into[key] = block.isEmpty ? nil : block
        }
        for (key, value) in fragment where !["apps", "handBack", "macros", "schemaVersion"].contains(key) {
            guard let part = value as? [String: Any], var entry = (part[SetupPackage.appTable(key)] as? [String: Any])?[app] else { continue }
            var block = into[key] as? [String: Any] ?? [:]
            var libraryMap: [String: String] = [:]
            for (table, items) in part.sorted(by: { $0.key > $1.key }) where table != SetupPackage.appTable(key) {   // materials before the cues that name them
                guard let items = items as? [String: Any] else { continue }
                var existing = block[table] as? [String: Any] ?? [:]
                for (name, item) in items.sorted(by: { $0.key < $1.key }) {
                    let item = SetupPackage.renaming(item, libraryMap)
                    var target = name, n = 2
                    while let other = existing[target], !SetupPackage.same(other, item) { target = Self.suffixed(name, n, limit: 40); n += 1 }
                    if target != name { libraryMap[name] = target; renamed.append((key, name, target)) }
                    else if existing[target] != nil { reused.append("\(key).\(name)") }
                    existing[target] = item
                }
                block[table] = existing
            }
            entry = SetupPackage.renaming(entry, libraryMap)
            var table = block[SetupPackage.appTable(key)] as? [String: Any] ?? [:]
            table[app] = entry; block[SetupPackage.appTable(key)] = table
            into[key] = block
        }
        return into
    }
    /// Set by the importer before `apply`: an asset's bytes in the package.
    package var packageData: (String) -> Data? = { _ in nil }

    package static func suffixed(_ name: String, _ n: Int, limit: Int) -> String {
        let tail = "-\(n)"
        return String(name.prefix(limit - tail.count)) + tail
    }
    package static func numbered(_ path: String, _ n: Int) -> String {
        guard let dot = path.lastIndex(of: "."), !path[dot...].contains("/") else { return path + "-\(n)" }
        return path[..<dot] + "-\(n)" + path[dot...]
    }
}
