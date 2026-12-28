// A zip file's list of entries, read from its central directory before anything is unpacked (XP-116). The check was
// the setup package's (`SetupPackage.checkZip` in the App), moved here unchanged so that every system refuses the same
// archives: the Windows archive runs it before `tar.exe`, the App before `ditto`.

import Foundation

public enum ZipDirectory {
    /// Why an archive is refused. The words the user reads are the caller's.
    public enum Problem: Error, Equatable {
        /// Too short, or no end-of-directory record.
        case notZip
        /// More entries than allowed, or the directory does not lie before its own end record.
        case directoryOrCount
        /// A directory record is cut short or does not start with its signature.
        case directory
        /// A name that is cut short or not UTF-8.
        case name
        /// A name that is absolute, has `..`, `.`, a backslash or a control character.
        case path(String)
        /// A symbolic link.
        case link(String)
        /// An entry whose size is in the 64-bit extension.
        case entryTooBig
        /// The entries together are larger than allowed.
        case totalTooBig
    }

    /// Checks every entry of the archive in `data`. `maxEntries` bounds the count the end record gives; `maxTotalBytes`
    /// the sum of the uncompressed sizes.
    public static func check(_ data: Data, maxEntries: Int, maxTotalBytes: Int) throws {
        func u16(_ at: Int) -> Int { Int(data[data.startIndex + at]) | Int(data[data.startIndex + at + 1]) << 8 }
        func u32(_ at: Int) -> Int { u16(at) | u16(at + 2) << 16 }
        guard data.count >= 22 else { throw Problem.notZip }
        var end = -1
        for at in stride(from: data.count - 22, through: max(0, data.count - 22 - 65535), by: -1) where u32(at) == 0x0605_4b50 { end = at; break }
        guard end >= 0 else { throw Problem.notZip }
        let count = u16(end + 10), size = u32(end + 12), offset = u32(end + 16)
        guard count <= maxEntries, offset + size <= end else { throw Problem.directoryOrCount }
        var at = offset, total = 0
        for _ in 0..<count {
            guard at + 46 <= end, u32(at) == 0x0201_4b50 else { throw Problem.directory }
            let madeBy = u16(at + 4) >> 8, uncompressed = u32(at + 24), nameLength = u16(at + 28)
            let extra = u16(at + 30), comment = u16(at + 32), external = u32(at + 38)
            guard at + 46 + nameLength <= end,
                  let name = String(data: data.subdata(in: data.startIndex + at + 46..<data.startIndex + at + 46 + nameLength), encoding: .utf8)
            else { throw Problem.name }
            let parts = name.split(separator: "/", omittingEmptySubsequences: false)
            guard name.first != "/", !name.contains("\\"), !parts.contains(".."), !parts.contains("."),
                  !name.unicodeScalars.contains(where: { $0.value < 0x20 }) else { throw Problem.path(name) }
            // Made on a Unix system (3), and the file type in the mode bits is a symbolic link (0o120000 of 0o170000).
            if madeBy == 3, (external >> 16) & 0o170000 == 0o120000 { throw Problem.link(name) }
            guard uncompressed != 0xFFFF_FFFF else { throw Problem.entryTooBig }
            total += uncompressed
            guard total <= maxTotalBytes else { throw Problem.totalTooBig }
            at += 46 + nameLength + extra + comment
        }
    }
}
