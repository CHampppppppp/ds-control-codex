import DSBase
import Foundation

/// XP-105 (design.md §4.3, §5): which app a configuration entry means, on either system.
///
/// In a schema-2 file an app is one of
///
///     app:chrome                                   a built-in alias: one row, the macOS bundle ID and the Windows id
///     mac:com.apple.Safari                         added on macOS (a bundle ID)
///     win:aumid:Microsoft.WindowsTerminal_8wekyb3d8bbwe!App
///     win:path:c:\program files\…\code.exe          added on Windows (an AUMID, a program's path, or a program name)
///     win:exe:code.exe
///
/// In memory (and in a schema-1 file) a macOS app is its bare bundle ID, as it always was, so everything that matches
/// apps on the Mac works unchanged. An alias is read as this system's id; an entry for the other system, and an alias
/// this system has no id for, stay as written: they never match here, are kept, and are written back as they were.
package enum AppRef {
    package struct Alias: Sendable {
        package let name: String
        package let mac: String?
        /// The Windows id without `win:` (`aumid:…`, `path:…`, `exe:…`).
        package let win: String?
    }
    /// Built-in aliases. Only apps that exist on both systems; the Windows column is a program name where the app has
    /// no stable AUMID. Kept short on purpose: a wrong row would move a user's settings to the wrong app.
    package static let aliases: [Alias] = [
        Alias(name: "chrome", mac: "com.google.Chrome", win: "exe:chrome.exe"),
        Alias(name: "edge", mac: "com.microsoft.edgemac", win: "exe:msedge.exe"),
        Alias(name: "firefox", mac: "org.mozilla.firefox", win: "exe:firefox.exe"),
        Alias(name: "vscode", mac: "com.microsoft.VSCode", win: "exe:Code.exe"),
        Alias(name: "slack", mac: "com.tinyspeck.slackmacgap", win: "exe:slack.exe"),
        Alias(name: "terminal", mac: "com.apple.Terminal", win: "aumid:Microsoft.WindowsTerminal_8wekyb3d8bbwe!App"),
        Alias(name: "files", mac: "com.apple.finder", win: "exe:explorer.exe"),
    ]
    static let aliasByName = Dictionary(uniqueKeysWithValues: aliases.map { ($0.name, $0) })
    static let aliasByMac = Dictionary(uniqueKeysWithValues: aliases.compactMap { a in a.mac.map { ($0, a.name) } })
    static let aliasByWin = Dictionary(uniqueKeysWithValues: aliases.compactMap { a in a.win.map { ($0, a.name) } })

    package static let macPrefix = "mac:", winPrefix = "win:", aliasPrefix = "app:"
    /// The system a configuration is read for: this one. Tests set the other to check how it reads there.
    package static var readingSystem: KeyCatalog.System = .current
    static let winKinds = ["aumid:", "path:", "exe:"]

    /// A bundle ID as the schema-1 checks took it.
    package static func isBundleID(_ text: String) -> Bool {
        text.range(of: "^[A-Za-z0-9][A-Za-z0-9._-]{0,254}$", options: .regularExpression) != nil
    }

    /// Written with a system prefix or as an alias (rather than as a bare bundle ID).
    package static func isPrefixed(_ text: String) -> Bool {
        text.hasPrefix(macPrefix) || text.hasPrefix(winPrefix) || text.hasPrefix(aliasPrefix)
    }

    /// A well-formed prefixed app (any alias name of the right shape, known or not: an unknown one is kept).
    package static func isValidPrefixed(_ text: String) -> Bool {
        if text.hasPrefix(macPrefix) { return isBundleID(String(text.dropFirst(macPrefix.count))) }
        if text.hasPrefix(aliasPrefix) {
            return text.dropFirst(aliasPrefix.count).range(of: "^[a-z0-9][a-z0-9-]{0,39}$", options: .regularExpression) != nil
        }
        guard text.hasPrefix(winPrefix) else { return false }
        let rest = text.dropFirst(winPrefix.count)
        guard let kind = winKinds.first(where: { rest.hasPrefix($0) }) else { return false }
        let id = rest.dropFirst(kind.count)
        return (1...1024).contains(id.utf8.count) && !id.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }

    /// An app key the configuration accepts: what a schema-1 check accepted (`legacy`), or a prefixed app.
    package static func isValidKey(_ text: String, legacy: (String) -> Bool = isBundleID) -> Bool {
        isPrefixed(text) ? isValidPrefixed(text) : legacy(text)
    }

    /// An entry for an app this system cannot match: the other system's, or an alias with no id here.
    package static func isElsewhere(_ text: String, on system: KeyCatalog.System = readingSystem) -> Bool {
        switch system {
        case .mac: return text.hasPrefix(winPrefix) || text.hasPrefix(aliasPrefix)
        case .win: return !text.hasPrefix(winPrefix)
        }
    }

    /// The key among `keys` (as they are in memory) that means the running application with these names (PAL's
    /// `RunningApp.names`, the most particular first). Windows does not tell upper from lower case in any of them.
    package static func key(for names: [String], in keys: some Sequence<String>, on system: KeyCatalog.System = readingSystem) -> String? {
        for name in names {
            switch system {
            case .mac: if let key = keys.first(where: { $0 == name }) { return key }
            case .win: if let key = keys.first(where: { $0.caseInsensitiveCompare(winPrefix + name) == .orderedSame }) { return key }
            }
        }
        return nil
    }

    /// As read: `mac:X` is `X`; an alias is this system's id when it has one.
    package static func inMemory(_ text: String, on system: KeyCatalog.System = readingSystem) -> String {
        if text.hasPrefix(macPrefix) { return String(text.dropFirst(macPrefix.count)) }
        if text.hasPrefix(aliasPrefix), let alias = aliasByName[String(text.dropFirst(aliasPrefix.count))] {
            switch system {
            case .mac: if let mac = alias.mac { return mac }
            case .win: if let win = alias.win { return winPrefix + win }
            }
        }
        return text
    }

    /// As written in schema 2. This system's app becomes its alias when the table has it (design.md §5 rule 3),
    /// otherwise it gets its prefix; the other system's entries are written exactly as they were read, never folded
    /// into an alias (that would hand them to this system's app on the next read).
    package static func forWriting(_ text: String, on system: KeyCatalog.System = readingSystem) -> String {
        if text.hasPrefix(aliasPrefix) { return text }
        if text.hasPrefix(winPrefix) {
            guard system == .win else { return text }
            return aliasByWin[String(text.dropFirst(winPrefix.count))].map { aliasPrefix + $0 } ?? text
        }
        let bundle = text.hasPrefix(macPrefix) ? String(text.dropFirst(macPrefix.count)) : text
        guard system == .mac else { return macPrefix + bundle }
        return aliasByMac[bundle].map { aliasPrefix + $0 } ?? macPrefix + bundle
    }
}

/// XP-105: what an `open` action or step opens. Schema 1 stores one string and the App guesses (a path starts with
/// `/` or `~`, an address has a scheme, anything else is an app's bundle ID, or a web address when no app has it);
/// schema 2 writes the kind: `{"app": …}`, `{"file": …}`, `{"url": …}`. In memory it is still the one string, so the
/// Mac opens exactly what it opened before.
package enum OpenTarget: Equatable {
    case app(String), file(String), url(String)

    /// The kind of a schema-1 target (or one read from schema 2 into memory).
    package init(_ target: String) {
        if Paths.isAbsolute(Paths.expandingTilde(target)) || Self.isWindowsPath(target) { self = .file(target) }
        else if AppRef.isPrefixed(target) { self = .app(target) }
        else if target.contains(":") { self = .url(target) }
        else { self = .app(target) }
    }

    /// XP-309: a path written on Windows (`C:\…`, `\\server\…`) is a file on either system, never an address.
    package static func isWindowsPath(_ target: String) -> Bool {
        target.range(of: #"^([A-Za-z]:[\\/]|\\\\)"#, options: .regularExpression) != nil
    }

    /// XP-309: what only the other system can open: a path written there (`C:\…` on a Mac, `/Users/…` on Windows) or
    /// an app only it has. Opening it here fails, and the person is told it is on the other computer.
    package static func elsewhere(_ target: String, on system: KeyCatalog.System = AppRef.readingSystem) -> Bool {
        switch OpenTarget(target) {
        case .app(let id): return system == .win && !AppRef.isPrefixed(id) ? onWindows(id) == nil : AppRef.isElsewhere(id, on: system)
        case .file(let path): return system == .mac ? isWindowsPath(path) : Paths.isMacPath(path)
        case .url: return false
        }
    }

    /// What a name without a prefix opens on Windows, as the shell is asked for it: a program by its file name (`chrome.exe`,
    /// `notepad`), or a web address (`github.com`, as the Mac opens one). nil for a Mac's bundle ID (`com.apple.finder`).
    package static func onWindows(_ name: String) -> String? {
        let parts = name.lowercased().split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count > 1, let first = parts.first, let last = parts.last else { return "exe:" + name + ".exe" }
        if last == "exe" { return "exe:" + name }
        if ["bat", "cmd", "msc", "cpl"].contains(last) { return name }
        // A bundle ID is an address written backwards: it begins with what an address ends with.
        let ends: Set<String> = ["com", "org", "net", "edu", "gov", "cn"]
        return ends.contains(last) || !ends.union(["io", "dev", "app", "co", "me", "ai", "us", "de", "jp", "uk", "fr"]).contains(first) ? "https://" + name : nil
    }

    /// Schema 2's object.
    package var object: [String: String] {
        switch self {
        // A name the schema-1 rules let through that is no app's id (`~name`): kept as the file it was taken for.
        case .app(let id): return AppRef.isValidKey(id) ? ["app": AppRef.forWriting(id)] : ["file": id]
        case .file(let path): return ["file": path]
        case .url(let address): return ["url": address]
        }
    }

    /// The in-memory string for a schema-2 object (nil when it is not one of the three, or an app is malformed).
    package static func inMemory(_ fields: [String: Configuration.JSON]) -> String? {
        guard fields.count == 1, let (kind, value) = fields.first, let text = value.text else { return nil }
        switch kind {
        case "app": return AppRef.isValidKey(text) ? AppRef.inMemory(text) : nil
        case "file": return !text.isEmpty && !AppRef.isPrefixed(text) ? text : nil
        case "url": return text.contains(":") && !AppRef.isPrefixed(text) ? text : nil
        default: return nil
        }
    }
}
