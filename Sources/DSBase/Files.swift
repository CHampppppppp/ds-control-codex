// Files (XP-103): what the code asks of the file system beyond what Foundation gives the same way on both systems.
//
// Foundation's own calls differ between macOS and Windows exactly where the configuration is careful: permissions
// are not kept on Windows, a link cannot be told from its target without a system call, and "is this file mine" has
// no Foundation spelling at all. These are the calls that were POSIX in
// DSConfig, with one meaning and two implementations:
//
//   Files.facts(path)                 what a path names, the link itself when it is one    lstat
//   Files.facts(path, followLinks:)   the same through links                               stat
//   Files.contents(of:most:)          the whole of a regular file, or a refusal            open, fstat, read, fstat
//   Files.contents(in:at:most:)       the same below a folder, by single names, no link followed   openat, O_NOFOLLOW
//   Files.appendPrivate(_:to:)        add to a file only this user can open                open(O_APPEND|O_CREAT|O_NOFOLLOW, 0600)
//   Files.writePrivate(_:to:)         put a whole private file in place in one step        write(.atomic) and 0600
//   Files.makePrivateFolder(_:)       a folder only this user can open                     createDirectory, 0700
//   Files.isPrivate(_:)               whether only this user can open what the path names
//
// FilesPOSIX.swift is the macOS half and FilesWindows.swift the Windows half. DSConfig calls them (XP-103 step f).
import Foundation

/// Which file it is: two looks give the same identity only when they saw the same file. A file put in place of
/// another under the same name has another identity.
package struct FileIdentity: Hashable, Sendable {
    /// The volume (the device on macOS, the volume's serial number on Windows).
    package var volume: UInt64
    /// The file on that volume (the inode on macOS; the file's 128-bit number on Windows, in two halves).
    package var high: UInt64
    package var low: UInt64

    package init(volume: UInt64, high: UInt64, low: UInt64) { self.volume = volume; self.high = high; self.low = low }
}

/// What a path names.
package struct FileFacts: Equatable, Sendable {
    package enum Kind: Sendable {
        case file, folder
        /// A name that stands for another: a symbolic link on macOS, a symbolic link or a junction on Windows.
        case link
        /// A pipe, a device, a socket.
        case other
    }
    package var kind: Kind
    /// Bytes, for a file.
    package var size: Int64
    /// Whether this user could have made it. On macOS the file's owner is this process's user. On Windows it is this
    /// user or the owner this process gives to what it makes (the Administrators group, for a process run as
    /// administrator).
    package var ownedByThisUser: Bool
    package var identity: FileIdentity

    package init(kind: Kind, size: Int64, ownedByThisUser: Bool, identity: FileIdentity) {
        self.kind = kind; self.size = size; self.ownedByThisUser = ownedByThisUser; self.identity = identity
    }
}

package enum Files {
    /// Whether Windows takes `name` for a device (`CON`, `nul.png`), whatever follows its first dot: Windows 11 refuses fewer
    /// of them than Windows 10. Names made here avoid them on every system.
    package static func namesDevice(_ name: String) -> Bool {
        let stem = name.prefix { $0 != "." }.uppercased()
        return ["CON", "PRN", "AUX", "NUL"].contains(stem)
            || stem.count == 4 && (stem.hasPrefix("COM") || stem.hasPrefix("LPT")) && "123456789".contains(stem.suffix(1))
    }
    /// `contents(in:at:most:)` by path: every name is looked at before the file is opened. What Windows uses (the POSIX
    /// half opens each name inside the last); built everywhere so it is tested everywhere.
    package static func contentsByPath(in root: String, at names: [String], most: Int) throws -> Data {
        guard try facts(root)?.kind == .folder else { throw Failure(.missing) }
        var path = root
        for (index, name) in names.enumerated() {
            // On Windows `a:b` is another stream of `a`, and a separator would be a second name.
            guard !name.isEmpty, name != ".", name != "..", !name.contains(where: { "/\\:".contains($0) }) else { throw Failure(.unopened) }
            path += "/" + name
            guard let found = try facts(path) else { throw Failure(.missing) }
            guard found.kind != .link else { throw Failure(.link) }
            guard found.kind == (index == names.count - 1 ? .file : .folder) else { throw Failure(.notFile) }
        }
        return try contents(of: path, most: most)
    }

    package struct Failure: Error, Equatable, Sendable {
        package enum Kind: Sendable {
            /// Nothing is there.
            case missing
            /// It is a link, where a link is not followed.
            case link
            /// It is there and is not a file (or not a folder, where a folder is wanted).
            case notFile
            /// The file is larger than the caller takes.
            case tooLarge
            /// The file was replaced or written while it was read.
            case changed
            /// The system refused; `code` is its number (errno on macOS, the Windows error code on Windows).
            case io
            /// The system would not open it, for a reason other than its not being there; `code` says why.
            case unopened
        }
        package var kind: Kind
        package var code: Int32

        package init(_ kind: Kind, _ code: Int32 = 0) { self.kind = kind; self.code = code }
    }

    /// Reads up to `count` bytes from an open file into the buffer: how many it read, 0 at the end, below 0 when the
    /// system refused. `contents(of:most:reader:)` reads through one; a test hands its own to make reads fail or to
    /// change the file in the middle. `Handle` is the system's: a descriptor on macOS, a HANDLE on Windows.
    package typealias Reader = (_ file: Handle, _ into: UnsafeMutableRawPointer, _ count: Int) -> Int
}
