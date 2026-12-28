// A folder of this user's private files (XP-202 step b): what the configuration does to `config.json`, `local.json`
// and the backup, with one meaning on both systems. A file is looked at, read whole or refused, written beside its
// place under a temporary name, and put in place in one step.
//
//   DescriptorFolder  (PrivateFolderPOSIX.swift)  the calls the App always made: the folder is held open and every
//                     name is looked up in it (openat, fstatat, renameat, unlinkat)
//   PathFolder        (below)  by path, over `Files`; what Windows uses, and built everywhere so it is tested everywhere
//
// `ConfigurationFileSystem` opens the one for this system.
import Foundation

/// One look at a file: another look gives the same stamp only when the file is the same one, unwritten since.
package struct FileStamp: Equatable, Sendable {
    package var identity: FileIdentity
    package var size: Int64
    /// When it was last written, and last changed in any way, in the system's own units.
    package var written: [Int64], changed: [Int64]
    package init(identity: FileIdentity, size: Int64, written: [Int64], changed: [Int64]) {
        self.identity = identity; self.size = size; self.written = written; self.changed = changed
    }
}

/// Names are single names in the folder. Anything that is not this user's regular file of at most `most` bytes (a link
/// too) is refused with `Files.Failure`.
package protocol PrivateFolder: AnyObject {
    var identity: FileIdentity { get }
    /// nil when nothing is there.
    func stamp(_ name: String, most: Int) throws -> FileStamp?
    func read(_ name: String, most: Int) throws -> (FileStamp, Data)?
    /// Writes `data` through to the disk under a new temporary name, for this user only, and gives the name.
    func stage(_ data: Data) throws -> String
    /// Puts `name` in the place of `other`, in one step.
    func rename(_ name: String, to other: String) -> Bool
    func remove(_ name: String) -> Bool
}

package final class PathFolder: PrivateFolder {
    private let path: String
    package let identity: FileIdentity

    /// `create` makes the missing folders, for this user only.
    package init(_ path: String, create: Bool) throws {
        guard Paths.isAbsolute(path) else { throw Files.Failure(.io) }
        if create { try Files.makePrivateFolder(path) }
        guard let found = try Files.facts(path) else { throw Files.Failure(.missing) }
        guard found.kind == .folder, found.ownedByThisUser else { throw Files.Failure(.notFile) }
        self.path = path; identity = found.identity
    }
    private func at(_ name: String) -> String { path.hasSuffix("/") ? path + name : path + "/" + name }

    package func stamp(_ name: String, most: Int) throws -> FileStamp? {
        guard let (facts, stamp) = try Files.look(at(name)) else { return nil }
        guard facts.kind == .file, facts.ownedByThisUser else { throw Files.Failure(facts.kind == .link ? .link : .notFile) }
        guard facts.size <= Int64(most) else { throw Files.Failure(.tooLarge) }
        return stamp
    }
    package func read(_ name: String, most: Int) throws -> (FileStamp, Data)? {
        guard let before = try stamp(name, most: most) else { return nil }
        let data = try Files.contents(of: at(name), most: most)
        guard try stamp(name, most: most) == before, Int64(data.count) == before.size else { throw Files.Failure(.changed) }
        return (before, data)
    }
    package func stage(_ data: Data) throws -> String {
        let name = ".dscontrol-" + UUID().uuidString + ".tmp"
        try Files.writePrivate(data, to: at(name))
        return name
    }
    package func rename(_ name: String, to other: String) -> Bool { Files.replace(at(other), with: at(name)) }
    package func remove(_ name: String) -> Bool { Files.remove(at(name)) }
}
