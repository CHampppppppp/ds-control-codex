// Paths (XP-103): what the code asks of a path written as text, one meaning on both systems.
//
// Foundation writes and cuts paths differently on Windows: the home folder
// and the current folder come with backslashes, `~` expands to a mix of both separators, `deletingLastPathComponent`
// is not still at a root, and a path is absolute without starting with `/`. On macOS each call here is the Foundation
// call the code made before, so nothing changes there. On Windows a path is written with forward slashes, the way
// `URL.path` gives it (`C:/Users/…`).
//
//   Paths.home                  the user's home folder                     NSHomeDirectory()
//   Paths.currentFolder         the process's current folder               FileManager.currentDirectoryPath
//   Paths.isAbsolute(_:)        whether a path names a place by itself     path.hasPrefix("/")
//   Paths.expandingTilde(_:)    `~` and `~/…` made full                    NSString.expandingTildeInPath
//   Paths.standardized(_:)      `.`, `..` and doubled separators removed   NSString.standardizingPath
//   Paths.parent(_:)            the folder a path is in; a root is its own NSString.deletingLastPathComponent
import Foundation

package enum Paths {
    #if os(Windows)
    package static var home: String { forward(FileManager.default.homeDirectoryForCurrentUser.path) }
    package static var currentFolder: String { forward(FileManager.default.currentDirectoryPath) }

    /// `C:/…`, `C:\…`, `\\server\share\…`, and a path that starts at the root of the current drive (`/…`, `\…`).
    package static func isAbsolute(_ path: String) -> Bool {
        let scalars = Array(path.unicodeScalars)
        if let first = scalars.first, first == "/" || first == "\\" { return true }
        guard scalars.count >= 3, scalars[1] == ":", scalars[2] == "/" || scalars[2] == "\\" else { return false }
        return ("A"..."Z").contains(scalars[0]) || ("a"..."z").contains(scalars[0])
    }
    package static func expandingTilde(_ path: String) -> String {
        if path == "~" { return home }
        if path.hasPrefix("~/") || path.hasPrefix("~\\") { return home + "/" + forward(String(path.dropFirst(2))) }
        return path
    }
    /// Forward slashes; no `.`, no doubled separator, `..` taken back where it can be; no trailing separator but at a root.
    package static func standardized(_ path: String) -> String {
        let text = forward(path)
        let (root, rest) = split(text)
        var parts: [Substring] = []
        for part in rest.split(separator: "/", omittingEmptySubsequences: true) {
            if part == "." { continue }
            if part == "..", let last = parts.last, last != ".." { parts.removeLast(); continue }
            if part == "..", !root.isEmpty { continue }
            parts.append(part)
        }
        let joined = parts.joined(separator: "/")
        return root.isEmpty ? (joined.isEmpty ? "." : joined) : root + joined
    }
    package static func parent(_ path: String) -> String {
        let text = forward(path)
        let (root, rest) = split(text)
        var trimmed = Substring(rest)
        while trimmed.hasSuffix("/") { trimmed = trimmed.dropLast() }
        guard let cut = trimmed.lastIndex(of: "/") else { return root.isEmpty ? "" : root }
        var head = trimmed[..<cut]
        while head.hasSuffix("/") { head = head.dropLast() }
        return root + head
    }

    private static func forward(_ path: String) -> String { path.replacingOccurrences(of: "\\", with: "/") }
    /// The root (`C:/`, `//server/share/`, `/`) and what follows it; no root for a relative path.
    private static func split(_ path: String) -> (root: String, rest: String) {
        if path.hasPrefix("//") {
            let parts = path.dropFirst(2).split(separator: "/", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count >= 2 else { return (path, "") }
            return ("//" + parts[0] + "/" + parts[1] + "/", parts.count > 2 ? String(parts[2]) : "")
        }
        if path.hasPrefix("/") { return ("/", String(path.dropFirst())) }
        let scalars = Array(path.unicodeScalars)
        if scalars.count >= 2, scalars[1] == ":" {
            let drive = String(path.prefix(2))
            let rest = path.dropFirst(2)
            return rest.hasPrefix("/") ? (drive + "/", String(rest.dropFirst())) : (drive, String(rest))
        }
        return ("", path)
    }
    #else
    package static var home: String { NSHomeDirectory() }
    package static var currentFolder: String { FileManager.default.currentDirectoryPath }
    package static func isAbsolute(_ path: String) -> Bool { path.hasPrefix("/") }
    package static func expandingTilde(_ path: String) -> String { (path as NSString).expandingTildeInPath }
    package static func standardized(_ path: String) -> String { (path as NSString).standardizingPath }
    package static func parent(_ path: String) -> String { (path as NSString).deletingLastPathComponent }
    #endif
}

extension Paths {
    /// XP-309: a path as a Mac writes it (`/Users/…`), which names nothing on Windows; `//server` is a Windows share.
    package static func isMacPath(_ path: String) -> Bool { path.hasPrefix("/") && !path.hasPrefix("//") }
}
