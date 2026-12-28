import AppKit

// XP-108 (written on Windows, not compiled on a Mac): the runner itself is in DSRuntime (`MacroRunner.swift` there);
// what stays is what needs this system.
extension MacroRunner {
    /// `open` steps: a scheme URL, a file path (`/` or `~`), otherwise an app's bundle ID.
    static func open(_ target: String) -> Bool {
        if target.hasPrefix("/") || target.hasPrefix("~") {
            return NSWorkspace.shared.open(URL(fileURLWithPath: (target as NSString).expandingTildeInPath))
        }
        // XP-105 (written on Windows, not compiled on a Mac): another system's app, or an alias with no Mac app, is
        // nothing to open here, and not an address either.
        if AppRef.isPrefixed(target) { return false }
        // XP-309: a Windows path (`C:\Windows`) names nothing here; its colon is no address's scheme.
        if OpenTarget.isWindowsPath(target) { return false }
        if target.contains(":"), let url = URL(string: target), url.scheme != nil { return NSWorkspace.shared.open(url) }
        // Design 14: `www.example.com` is no app's bundle ID, so it is opened as a web address.
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: target) else {
            return target.contains(".") && URL(string: "https://" + target).map { NSWorkspace.shared.open($0) } ?? false
        }
        NSWorkspace.shared.openApplication(at: app, configuration: .init()); return true
    }
    static func validOpen(_ target: String) -> Bool { KeyTable.validOpen(target) }   // AC-CORE: in the library
}

/// R7: the keyboard's media keys, sent as system-defined events like the real keys (AC-CORE: the names are in the
/// configuration library, `PadInput.swift`).
extension MediaKey {
    private var code: Int {
        switch self {
        case .volume_up: return 0; case .volume_down: return 1; case .volume_mute: return 7
        case .media_play: return 16; case .media_next: return 17; case .media_prev: return 18
        }
    }
    @discardableResult func send() -> Bool {
        if Desktop.dryRun { return true }
        for state in [0xa, 0xb] {   // key down, key up
            guard let event = NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: .init(rawValue: UInt(state << 8)),
                                                 timestamp: 0, windowNumber: 0, context: nil, subtype: 8,
                                                 data1: code << 16 | state << 8, data2: -1)?.cgEvent else { return false }
            LiveEvents.post(event)
        }
        return true
    }
}
