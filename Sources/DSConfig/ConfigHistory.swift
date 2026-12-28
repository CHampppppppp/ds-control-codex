import DSBase
import Foundation

/// AC-CORE: the version history, `~/.config/ds-pad/history/`. `ledger.jsonl` gets one short line per commit that
/// changed the configuration (never rewritten, never cut); `versions/<hash>.json` holds each version's `config.json`
/// content (`Configuration.fileObject`), so `revert` and `show-version` can bring it back. Only `config.json` content
/// ever goes in: nothing from `local.json` (cards, memo, microphone, hand-off) and never the hand-off passphrase,
/// which is not part of a configuration at all (`LocalStore.secretKeys`, in the user defaults).
///
/// Writing is best effort and off the caller's thread: a commit that reached `config.json` stands even when its
/// history line cannot be written; the failure is kept in `lastError` for `status`.
package final class ConfigHistory {
    /// One ledger line. A value bigger than `inlineLimit` bytes in an operation is replaced by
    /// `{"$version": <after>}`: the version file has it.
    package struct Entry: Equatable {
        package var seq: Int
        package var time: String
        package var actor: String
        package var opId: String?
        /// The hash of `{base, ops, actor}`: what an operation id stands for.
        package var request: String
        package var parent: String
        package var after: String
        package var ruleVersion: String
        package var ops: [[String: Any]]

        package init(seq: Int, time: String, actor: String, opId: String?, request: String, parent: String, after: String,
                     ruleVersion: String, ops: [[String: Any]]) {
            self.seq = seq; self.time = time; self.actor = actor; self.opId = opId; self.request = request
            self.parent = parent; self.after = after; self.ruleVersion = ruleVersion; self.ops = ops
        }
        package var json: [String: Any] {
            var o: [String: Any] = ["seq": seq, "time": time, "actor": actor, "request": request, "parent": parent,
                                    "after": after, "ruleVersion": ruleVersion, "ops": ops]
            if let opId { o["opId"] = opId }
            return o
        }
        package init?(json o: [String: Any]) {
            guard let seq = o["seq"] as? Int, let time = o["time"] as? String, let actor = o["actor"] as? String,
                  let request = o["request"] as? String, let parent = o["parent"] as? String, let after = o["after"] as? String,
                  let ruleVersion = o["ruleVersion"] as? String, let ops = o["ops"] as? [[String: Any]] else { return nil }
            self.init(seq: seq, time: time, actor: actor, opId: o["opId"] as? String, request: request, parent: parent,
                      after: after, ruleVersion: ruleVersion, ops: ops)
        }
        package static func == (a: Entry, b: Entry) -> Bool { CanonicalJSON.encode(a.json) == CanonicalJSON.encode(b.json) }
    }

    package static let inlineLimit = 1024
    /// Version files kept; older ones go (the ledger lines stay). A revert to a version that is gone is refused.
    package static let keptVersions = 200

    package let directory: URL
    private let queue = DispatchQueue(label: "dscontrol.configuration-history")
    private var error: String?
    private var entries: [Entry] = []

    private var takenEntries: [Entry] = []

    package init(directory: URL) {
        self.directory = directory
        entries = Self.read(directory.appendingPathComponent("ledger.jsonl"))
        takenEntries = Self.read(directory.appendingPathComponent("taken.jsonl"))
    }

    /// AC-RED H1 (I5): an operation id whose commit changed nothing has no ledger line (no version was made), but the
    /// id is still taken, across restarts: `taken.jsonl` keeps it with what it asked for.
    package var takenFile: URL { directory.appendingPathComponent("taken.jsonl") }
    package var taken: [Entry] { queue.sync { takenEntries } }
    package func take(_ entry: Entry) {
        queue.sync { takenEntries.append(entry) }
        queue.async { [self] in
            do {
                try Self.privateFolder(directory)
                let line = Data((CanonicalJSON.encode(entry.json) + "\n").utf8)
                try Self.appendPrivate(line, to: takenFile)
            } catch {
                self.error = "taken \(entry.opId ?? ""): \(error.localizedDescription)"
            }
        }
    }

    /// XP-103: private folders, files and appends through DSBase (0700 / 0600 and no following a link on macOS; on
    /// Windows an access list with only this user). A failure reads as it did when these were POSIX calls.
    private static func privateFolder(_ url: URL) throws {
        do { try Files.makePrivateFolder(url.path) } catch { throw CocoaError(.fileWriteUnknown) }
    }
    private static func appendPrivate(_ line: Data, to url: URL) throws {
        do { try Files.appendPrivate(line, to: url.path) } catch { throw CocoaError(.fileWriteUnknown) }
    }

    package var ledger: URL { directory.appendingPathComponent("ledger.jsonl") }
    package var versions: URL { directory.appendingPathComponent("versions", isDirectory: true) }

    /// The last failure to write the history, cleared by the next write that works.
    package var lastError: String? { queue.sync { error } }
    /// Every line, oldest first (what this process wrote included, even before it reaches the disk).
    package var all: [Entry] { queue.sync { entries } }
    /// Waits for the writes queued so far.
    package func flush() { queue.sync {} }

    /// Queues one commit: the versions it names that are not stored yet, then its line.
    package func append(_ entry: Entry, versions contents: [String: [String: Any]]) {
        queue.sync { entries.append(entry) }
        queue.async { [self] in
            do {
                try Self.privateFolder(versions)
                for (hash, content) in contents {
                    let file = versions.appendingPathComponent(hash + ".json")
                    if FileManager.default.fileExists(atPath: file.path) { continue }
                    try Files.writePrivate(Data(CanonicalJSON.encode(content).utf8), to: file.path)
                }
                let line = Data((CanonicalJSON.encode(entry.json) + "\n").utf8)
                try Self.appendPrivate(line, to: ledger)
                prune(keeping: Set([entry.after, entry.parent]))
                error = nil
            } catch {
                self.error = "\(entry.seq): \(error.localizedDescription)"
            }
        }
    }

    /// A stored version's `config.json` content.
    package func version(_ hash: String) -> [String: Any]? {
        guard hash.count == 64, hash.allSatisfy({ $0.isHexDigit }) else { return nil }
        flush()
        guard let data = try? Data(contentsOf: versions.appendingPathComponent(hash + ".json")) else { return nil }
        return StrictRead.object(data)   // XP-103: its numbers exactly, so a revert gives back the same version
    }

    package var nextSeq: Int { queue.sync { (entries.last?.seq ?? 0) + 1 } }

    private func prune(keeping kept: Set<String>) {
        let manager = FileManager.default
        guard let files = try? manager.contentsOfDirectory(at: versions, includingPropertiesForKeys: [.contentModificationDateKey]),
              files.count > Self.keptVersions else { return }
        let dated = files.map { ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) }
        for (file, _) in dated.sorted(by: { $0.1 < $1.1 }).prefix(files.count - Self.keptVersions)
        where !kept.contains(file.deletingPathExtension().lastPathComponent) {
            try? manager.removeItem(at: file)
        }
    }

    private static func read(_ file: URL) -> [Entry] {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap {
            (try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]).flatMap { Entry(json: $0) }
        }
    }

    /// Operations as a ledger line keeps them: a big value is a pointer to the version file.
    package static func small(_ ops: [[String: Any]], after: String) -> [[String: Any]] {
        ops.map { op in
            guard let value = op["value"], CanonicalJSON.encode(value).utf8.count > inlineLimit else { return op }
            var short = op
            short["value"] = ["$version": after]
            return short
        }
    }
}
