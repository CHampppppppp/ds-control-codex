import DSBase
import Foundation

/// XP-104 (design.md §5, roadmap D6): configuration schema 2.
///
/// What changes from schema 1:
/// - a macro's keys are names (`"keys": ["PrimaryLeft", "KeyC"]`, or per system `{"mac": […], "win": […]}`) instead of
///   macOS key codes (`"keyCodes": [55, 8]`); `Configuration.keysField` writes them, `Configuration.keyPlan` reads both;
/// - two actions are renamed for what they do rather than the Mac keys: `cmd_tab` → `app_switch`, `cmd_grave` →
///   `window_cycle`. The old names stay readable for good;
/// - `schemaVersion` is 2.
/// (Apps as `AppRef` and typed `open` targets are XP-105.)
///
/// Reading: both versions. Writing: `Configuration.writtenSchema`, which is still 1 — the App keeps writing schema 1
/// until the switch, which needs its file-format tests re-recorded and is the maintainer's call (XP-104 work.md). When
/// it switches, `backUpBeforeFirstWrite` keeps the schema-1 file as `config.v1.json` first (D6: one-way upgrade with a
/// backup; an older App cannot read schema 2).
package enum SchemaV2 {
    /// Schema-1 action name → schema-2 name.
    package static let renamedActions: [String: String] = ["cmd_tab": "app_switch", "cmd_grave": "window_cycle"]
    static let readableActions: [String: String] = Dictionary(uniqueKeysWithValues: renamedActions.map { ($1, $0) })

    /// XP-105: the objects whose keys are apps, by path (`*` is any key).
    static let appKeyed: [[String]] = [["apps"], ["handBack"], ["light", "apps"], ["haptics", "appBindings"],
                                       ["triggerEffects", "apps"], ["agent", "apps"], ["trash", "*", "apps"]]
    static func keysAreApps(_ path: [String]) -> Bool {
        appKeyed.contains { pattern in pattern.count == path.count && zip(pattern, path).allSatisfy { $0 == "*" || $0 == $1 } }
    }
    /// A macro step: an element of a `steps` array.
    static func isStep(_ path: [String]) -> Bool { path.count >= 2 && path[path.count - 2] == "steps" && path.last == "#" }

    /// An `open:` action string with its target changed (other strings as they are).
    static func openAction(_ text: String, _ change: (String) -> String) -> String {
        guard text.hasPrefix("open:"), case .open(let target)? = Configuration.Action(rawValue: text) else { return text }
        let changed = change(target)
        return KeyTable.validOpen(changed) ? Configuration.Action.open(changed).rawValue : text
    }

    /// A parsed file as the reader knows it: the schema-2 action names turned into the old ones (every string that
    /// is exactly a new name, and a key of `macros`), apps as in memory (`AppRef.inMemory`), and typed `open` targets
    /// as the one string. Done for schema 1 too: a schema-1 file may hold what a schema-2 one does (written by a newer
    /// App before the switch), and none of it means anything else there.
    package static func readable(_ value: Configuration.JSON) -> Configuration.JSON { readable(value, path: []) }

    static func readable(_ value: Configuration.JSON, path: [String]) -> Configuration.JSON {
        switch value {
        case .string(let text):
            return .string(openAction(readableActions[text] ?? text) { AppRef.inMemory($0) })
        case .array(let items): return .array(items.map { readable($0, path: path + ["#"]) })
        case .object(let fields):
            var out: [String: Configuration.JSON] = [:]
            if keysAreApps(path) {
                // An entry written for this system wins over an alias that means the same app.
                for (key, item) in fields.sorted(by: { ($0.key.hasPrefix(AppRef.aliasPrefix) ? 1 : 0, $0.key) < ($1.key.hasPrefix(AppRef.aliasPrefix) ? 1 : 0, $1.key) }) {
                    let id = AppRef.isValidPrefixed(key) ? AppRef.inMemory(key) : key
                    if out[id] == nil { out[id] = readable(item, path: path + [key]) }
                }
                return .object(out)
            }
            for (key, item) in fields {
                if key == "macros", case .object(let macros) = item {
                    var renamed: [String: Configuration.JSON] = [:]
                    for (id, plan) in macros { renamed[readableActions[id] ?? id] = readable(plan, path: path + [key, id]) }
                    out[key] = .object(renamed)
                } else if key == "open", isStep(path), case .object(let typed) = item {
                    // Left as it is when it is not a typed target: the reader then says what is wrong at `.open`.
                    out[key] = OpenTarget.inMemory(typed).map(Configuration.JSON.string) ?? item
                } else if key == "open", isStep(path), case .string(let text) = item {
                    out[key] = .string(AppRef.inMemory(text))
                } else {
                    out[key] = readable(item, path: path + [key])
                }
            }
            return .object(out)
        default: return value
        }
    }

    /// The writer's object (schema-1 form) in schema-2 form: new action names, apps as `AppRef`, typed targets.
    static func renamedForWriting(_ root: [String: Any]) -> [String: Any] {
        func walk(_ value: Any, path: [String]) -> Any {
            if let text = value as? String {
                return openAction(renamedActions[text] ?? text) { target in
                    if case .app(let id) = OpenTarget(target) { return AppRef.forWriting(id) }
                    return target
                }
            }
            if let items = value as? [Any] { return items.map { walk($0, path: path + ["#"]) } }
            if let fields = value as? [String: Any] {
                var out: [String: Any] = [:]
                let macros = path.last == "macros", apps = keysAreApps(path)
                for (key, item) in fields {
                    let name = macros ? (renamedActions[key] ?? key) : apps ? AppRef.forWriting(key) : key
                    if key == "open", isStep(path), let target = item as? String {
                        out[name] = OpenTarget(target).object
                    } else {
                        out[name] = walk(item, path: path + [key])
                    }
                }
                return out
            }
            return value
        }
        return walk(root, path: []) as! [String: Any]
    }

    /// A schema-1 (or schema-2) file as schema 2: read with the App's own reader and written back the way the App
    /// writes (only what differs from the defaults). Anything the reader refuses is refused here too.
    package static func migrate(_ data: Data) throws -> Data {
        try Configuration.candidate(data, cli: Configuration.CLI()).encoded(differencesOnly: true, schema: 2)
    }

    /// The name the schema-1 file is kept under, beside the configuration.
    package static let backupName = "config.v1.json"

    /// Whether a file names any keys (`keys` in a plan of `macros`): what an App older than Windows cannot read.
    /// The first file that does is written only after the one before it is kept as `backupName` (2026-12-22: the
    /// file stays schema 1 and older Apps read it, until a chord needs a key a Mac lacks or keys per system).
    package static func namesKeys(_ data: Data) -> Bool {
        guard let root = StrictRead.object(data), let macros = root["macros"] else { return false }
        func search(_ value: Any) -> Bool {
            if let object = value as? [String: Any] { return object["keys"] != nil || object.values.contains(where: search) }
            if let array = value as? [Any] { return array.contains(where: search) }
            return false
        }
        return search(macros)
    }

    /// Before the first schema-2 write over `path`: when the file there is schema 1, keep its bytes beside it as
    /// `config.v1.json` (an older backup is not overwritten). Returns the backup's path when one was written.
    @discardableResult
    package static func backUpBeforeFirstWrite(_ path: String) throws -> String? {
        guard let data = try Configuration.read(path, optional: true, readBytes: Files.systemRead),
              let root = StrictRead.object(data), (root["schemaVersion"] as? NSNumber)?.intValue == 1 else { return nil }
        let backup = Paths.parent(path) + "/" + backupName
        guard try Files.facts(backup) == nil else { return nil }
        try Files.writePrivate(data, to: backup)
        return backup
    }
}
