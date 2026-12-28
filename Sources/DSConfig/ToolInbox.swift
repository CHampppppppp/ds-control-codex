import DSBase
import Foundation

/// AC-COVER B5: a file a command hands to the App (`dsctl voice import <file>`). `dsctl` copies it, under a name of its
/// own, into a folder only this user can open; the call carries that name (`CLIRequest.inbox`) and the App reads the
/// copy there, so the App never opens a path an Agent names. The App removes the copy once it is used; a copy left
/// behind (the App was not running, `dsctl` was stopped) is removed when the next one is taken.
package enum ToolInbox {
    /// What `dsctl` copies at most: what Workshop accepts to edit.
    package static let maxBytes = Assets.rawBytes
    /// A copy older than this is left over.
    package static let stale: TimeInterval = 3600

    /// `inbox` in the data folder; `DS_CONTROL_TOOL_INBOX` overrides it (tests).
    package static func folder(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let path = environment["DS_CONTROL_TOOL_INBOX"], !path.isEmpty { return URL(fileURLWithPath: path, isDirectory: true) }
        return URL(fileURLWithPath: AppFolders.data() + "/inbox", isDirectory: true)
    }

    /// A name `put` gives: 32 hex digits and the file's own extension.
    package static func valid(_ name: String) -> Bool {
        name.range(of: #"^[0-9a-f]{32}\.[a-z0-9]{1,8}$"#, options: .regularExpression) != nil
    }

    package enum Failure: Error, Equatable {
        case unreadable, notFile, tooLarge, missing
        package var key: String {
            switch self {
            case .unreadable: "cli.inbox.unreadable.error"
            case .notFile: "cli.inbox.notFile.error"
            case .tooLarge: "cli.inbox.tooLarge.error"
            case .missing: "cli.inbox.missing.error"
            }
        }
    }

    /// `dsctl`: copies the file the Agent named in; the name it has there.
    package static func put(_ source: URL, folder: URL = folder()) throws -> String {
        // XP-103: DSBase's file calls (stat, then a private folder and file; on Windows an access list with only this user).
        guard let facts = (try? Files.facts(source.path, followLinks: true)) ?? nil else { throw Failure.unreadable }
        guard facts.kind == .file else { throw Failure.notFile }
        guard facts.size <= Int64(maxBytes) else { throw Failure.tooLarge }
        guard let data = try? Data(contentsOf: source), data.count <= maxBytes else { throw Failure.unreadable }
        try Files.makePrivateFolder(folder.path)
        let ext = source.pathExtension.lowercased()
        let name = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
            + "." + (ext.range(of: "^[a-z0-9]{1,8}$", options: .regularExpression) != nil ? ext : "bin")
        let target = folder.appendingPathComponent(name)
        do { try Files.writePrivate(data, to: target.path) } catch { throw Failure.unreadable }
        return name
    }

    /// The App: the copy of that name, a regular file of this user directly in the folder (no link on the way).
    package static func file(_ name: String, folder: URL = folder()) throws -> URL {
        guard valid(name) else { throw Failure.missing }
        guard let place = (try? Files.facts(folder.path)) ?? nil, place.kind == .folder, place.ownedByThisUser else { throw Failure.missing }
        let url = folder.appendingPathComponent(name)
        guard let facts = (try? Files.facts(url.path)) ?? nil else { throw Failure.missing }
        guard facts.kind == .file, facts.ownedByThisUser else { throw Failure.notFile }
        guard facts.size <= Int64(maxBytes) else { throw Failure.tooLarge }
        return url
    }

    package static func remove(_ name: String, folder: URL = folder()) {
        guard valid(name) else { return }
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
    }

    /// Copies left over from earlier calls.
    package static func sweep(folder: URL = folder(), now: Date = Date()) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names where valid(name) {
            let url = folder.appendingPathComponent(name)
            guard let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                  now.timeIntervalSince(modified) > stale else { continue }
            try? FileManager.default.removeItem(at: url)
        }
    }
}
