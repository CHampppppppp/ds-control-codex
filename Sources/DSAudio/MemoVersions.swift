import DSBase
import DSConfig
import DSRuntime
import Foundation

/// AC-COVER B9: what a note said before each change `dsctl` made to it, so an Agent's edit can always be taken back.
/// Kept in the App's own folder, not the notes folder, so the user's folder holds only their notes: one folder per
/// note id, one whole file per version (`1.md`, `2.md`…, numbers never reused), its time of change the time it was
/// kept. The first version (the text before any Agent touched it) always stays; of the rest, the newest 19.
package struct MemoVersions {
    package var root: URL
    package init(root: URL) { self.root = root }
    package static let shipped = URL(fileURLWithPath: AppFolders.data() + "/memo-versions", isDirectory: true)
    package static let most = 20

    package struct Version { package var number: Int; package var saved: Date; package var file: String }

    private func folder(_ id: String) -> URL? {
        MemoNote.validID(id) ? root.appendingPathComponent(id, isDirectory: true) : nil
    }
    private func numbers(_ id: String) -> [Int] {
        guard let folder = folder(id) else { return [] }
        return ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .compactMap { $0.hasSuffix(".md") ? Int($0.dropLast(3)) : nil }.filter { $0 > 0 }.sorted()
    }
    /// Oldest first.
    package func list(_ id: String) -> [Version] {
        guard let folder = folder(id) else { return [] }
        return numbers(id).compactMap { n in
            let file = folder.appendingPathComponent("\(n).md")
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
            let saved = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return Version(number: n, saved: saved, file: text)
        }
    }
    /// Keeps `file` as the note's next version, unless it is what the newest one already says; the version's number.
    @discardableResult package func keep(_ id: String, file: String, at time: Date = AppEngine.clock.wallNow) throws -> Int {
        guard let folder = folder(id) else { throw MemoError(L10n.t("app.memo.versionID.error", ["id": id])) }
        let have = numbers(id)
        if let last = have.last, (try? String(contentsOf: folder.appendingPathComponent("\(last).md"), encoding: .utf8)) == file { return last }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let number = (have.last ?? 0) + 1, target = folder.appendingPathComponent("\(number).md")
        try file.write(to: target, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.modificationDate: time], ofItemAtPath: target.path)
        let all = have + [number]
        if all.count > Self.most {
            for old in all.dropFirst().dropLast(Self.most - 1) { try? FileManager.default.removeItem(at: folder.appendingPathComponent("\(old).md")) }
        }
        return number
    }
}
