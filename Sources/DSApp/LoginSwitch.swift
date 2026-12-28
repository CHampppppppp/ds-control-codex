// LoginSwitch.swift — starting with the session, as the menu and the settings page both switch it. How a system keeps it is `LoginParts`.
import PAL

/// On the engine.
package final class LoginSwitch {
    private let parts: LoginParts
    private var known: LoginItemState?
    /// What went wrong the last time it was switched.
    package private(set) var error: String?
    /// It was switched, from either place.
    package var onChange: () -> Void = {}
    package init(_ parts: LoginParts) { self.parts = parts }

    /// As it was last read: the page is told four times a second, and asking the system is not free.
    package var state: LoginItemState { known ?? read() }
    /// Asks the system: it may have been changed in the system's own list since.
    @discardableResult package func read() -> LoginItemState {
        let now = parts.state()
        known = now
        return now
    }
    /// Answers what went wrong. Switched off in the system's own list: only there can it be switched on again, so that opens.
    @discardableResult package func set(_ on: Bool) -> String? {
        error = nil
        if on, read() == .offBySystem { parts.settings() } else {
            error = parts.set(on)
            // A Mac also says it cannot find a program that never asked before; now it has.
            let now = read()
            if on, error == nil { if now == .offBySystem { parts.settings() } else if now == .unavailable { error = parts.unavailable() } }
        }
        onChange()
        return error
    }
    /// For the page; nil: this build cannot start with the session, and the page has no switch for it.
    package var status: [String: Any]? {
        let name: String? = switch state {
        case .on: "on"
        case .off: "off"
        case .offBySystem: "blocked"
        case .unavailable: parts.unavailable() == nil ? nil : "off"
        }
        return name.map { ["state": $0, "default": parts.byInstaller.value != nil] }
    }
}
