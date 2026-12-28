// MAC-INSTALL: what the App's own update (Sources/ds-pad/AppUpdate.swift) needs of macOS.
import AppKit
import Security

public enum MacUpdate {
    /// Whole, unchanged, and signed as the running App is: its own requirement names our bundle and our certificate.
    public static func isSignedAsThisApp(_ app: URL) -> Bool {
        var me: SecCode?, mine: SecStaticCode?, requirement: SecRequirement?, code: SecStaticCode?
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me, SecCodeCopyStaticCode(me, [], &mine) == errSecSuccess, let mine,
              SecCodeCopyDesignatedRequirement(mine, [], &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else { return false }
        return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
    }

    /// Every disk opened from now on, for as long as the App runs.
    public static func onDisk(_ opened: @escaping (URL) -> Void) {
        _ = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: .main) { note in
            if let disk = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL { opened(disk) }
        }
    }

    /// The disks that are open now.
    public static func disks() -> [URL] {
        FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: .skipHiddenVolumes) ?? []
    }
    /// Waits for it, so not on the main thread; one that is in use stays, and nothing is said. Not NSWorkspace's
    /// `unmountAndEjectDevice`: it leaves the image itself attached, and opening its file again then shows nothing (macOS 27.2.1).
    public static func eject(_ disk: URL) {
        let done = DispatchSemaphore(value: 0)
        FileManager.default.unmountVolume(at: disk, options: [.allPartitionsAndEjectDisk, .withoutUI]) { _ in done.signal() }
        done.wait()
    }

    /// Asks in a window of its own; a modal window is above the disk's, which Finder has just brought to the front.
    /// Run from the run loop, not from a block of the main queue: such a block would hold back every other one until the
    /// answer, and with them the controller.
    public static func ask(_ title: String, _ text: String, _ action: String, _ later: String?, _ answer: @escaping (Bool) -> Void) {
        MacQuit.fromRunLoop {
            let alert = NSAlert()
            alert.messageText = title; alert.informativeText = text
            alert.addButton(withTitle: action); if let later { alert.addButton(withTitle: later) }
            NSApplication.shared.activate()
            answer(alert.runModal() == .alertFirstButtonReturn)
        }
    }
}
