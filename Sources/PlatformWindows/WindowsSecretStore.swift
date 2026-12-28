// The Windows half of PAL's SecretStore (XP-202): each secret in a file of its own that only this user can open, its
// content sealed by the system for this user on this computer (DPAPI). Copied elsewhere the file says nothing.
import DSBase
import Foundation
import PAL
import WinSDK

public final class WindowsSecretStore: SecretStore, Sendable {
    /// What a sealed secret may be at most when read back; the app's are a line of text.
    private static let most = 1 << 20
    private let folder: String

    /// `folder`: where the files are; nil for `Secrets` in the app's data folder. Made when the first secret is kept.
    public init(folder: String? = nil) { self.folder = folder ?? AppFolders.data() + "/Secrets" }

    /// nil for a name that is not a plain word: it becomes a file name.
    private func path(_ name: String) -> String? {
        guard !name.isEmpty, name.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) }) else { return nil }
        return folder + "/" + name + ".secret"
    }

    public func read(_ name: String) -> Data? {
        guard let path = path(name), let sealed = try? Files.contents(of: path, most: Self.most) else { return nil }
        return Self.pass(sealed, sealing: false)
    }

    public func write(_ name: String, _ secret: Data?) -> Bool {
        guard let path = path(name) else { return false }
        do {
            guard let secret else {
                if try Files.facts(path) != nil { try FileManager.default.removeItem(atPath: path) }
                return true
            }
            guard let sealed = Self.pass(secret, sealing: true) else { return false }
            try Files.makePrivateFolder(folder)
            try Files.writePrivate(sealed, to: path)
            return true
        } catch { return false }
    }

    private static func pass(_ data: Data, sealing: Bool) -> Data? {
        var bytes = [UInt8](data), out = DATA_BLOB()
        let count = DWORD(bytes.count)
        if bytes.isEmpty { bytes = [0] }                    // an address even when there is nothing
        let done = bytes.withUnsafeMutableBufferPointer { buffer in
            var input = DATA_BLOB(cbData: count, pbData: buffer.baseAddress)
            let flags = DWORD(CRYPTPROTECT_UI_FORBIDDEN)
            return sealing ? CryptProtectData(&input, nil, nil, nil, nil, flags, &out) : CryptUnprotectData(&input, nil, nil, nil, nil, flags, &out)
        }
        guard done else { return nil }
        defer { LocalFree(out.pbData) }
        return out.cbData == 0 ? Data() : Data(bytes: out.pbData, count: Int(out.cbData))
    }
}
