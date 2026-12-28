import Foundation
import CryptoKit
import Security

/// What the App sees to itself however it was put into Applications: the download's flag, and permissions left by another signer.
enum AppInstallation {
    static let quarantine = "com.apple.quarantine"
    /// Removes the quarantine flag from `bundle` and everything in it. Files the user cannot change are skipped.
    static func clearQuarantine(_ bundle: URL) {
        var paths = [bundle.path]
        if let walk = FileManager.default.enumerator(atPath: bundle.path) {
            for case let relative as String in walk { paths.append(bundle.appendingPathComponent(relative).path) }
        }
        for path in paths { _ = removexattr(path, quarantine, XATTR_NOFOLLOW) }
    }

    /// The App's real location when macOS runs it from a temporary translocated copy; nil when it does not.
    static func translocatedOriginal(_ bundle: URL = Bundle.main.bundleURL) -> URL? {
        typealias IsTranslocated = @convention(c) (CFURL, UnsafeMutablePointer<Bool>, UnsafeMutablePointer<Unmanaged<CFError>?>?) -> Bool
        typealias Original = @convention(c) (CFURL, UnsafeMutablePointer<Unmanaged<CFError>?>?) -> Unmanaged<CFURL>?
        let handle = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT
        guard let isSymbol = dlsym(handle, "SecTranslocateIsTranslocatedURL"),
              let originalSymbol = dlsym(handle, "SecTranslocateCreateOriginalPathForURL") else {
            return bundle.path.contains("/AppTranslocation/") ? URL(fileURLWithPath: "/Applications/DS Control.app") : nil
        }
        var translocated = false
        guard unsafeBitCast(isSymbol, to: IsTranslocated.self)(bundle as CFURL, &translocated, nil), translocated,
              let original = unsafeBitCast(originalSymbol, to: Original.self)(bundle as CFURL, nil) else { return nil }
        return original.takeRetainedValue() as URL
    }

    // MARK: Permissions left by another signer

    /// SHA-1 of the leaf certificate `bundle` is signed with; nil when it is unsigned or unreadable.
    static func signerLeaf(_ bundle: URL) -> Data? {
        var code: SecStaticCode?, info: CFDictionary?
        guard SecStaticCodeCreateWithPath(bundle as CFURL, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let certificates = (info as? [String: Any])?[kSecCodeInfoCertificates as String] as? [SecCertificate],
              let leaf = certificates.first else { return nil }
        return Data(Insecure.SHA1.hash(data: SecCertificateCopyData(leaf) as Data))
    }

    /// System Settings keeps each permission tied to the signature that was granted it. After a change of signer the
    /// old entries stay listed, switched on, yet do nothing for the new App; they are removed so the App asks afresh.
    static var resetPermissions: () -> Bool = {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        process.arguments = ["reset", "All", "com.lunar13737.ds-control"]
        do { try process.run(); process.waitUntilExit(); return process.terminationStatus == 0 } catch { return false }
    }

    static let signerKey = "installedSignerLeaf"
    /// The App's own check at launch, for every way it can have been installed: the signer it last ran with differs, or
    /// it never recorded one and holds no Accessibility grant (the old signer's entry is the likely reason). True when
    /// the permissions were reset.
    @discardableResult
    static func forgetPermissionsOfAnotherSigner(current: Data?, defaults: UserDefaults = .standard, trusted: () -> Bool) -> Bool {
        guard let current else { return false }
        let previous = defaults.data(forKey: signerKey)
        guard previous != current else { return false }
        defaults.set(current, forKey: signerKey)
        guard previous != nil || !trusted() else { return false }
        return resetPermissions()
    }
}
