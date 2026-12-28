// XP-310 (2026-12-23): which keys the Doubao input method takes for its voice input, and what to say when they cannot reach it.
//
// Its configuration is read, never written: `%APPDATA%\DoubaoIme\conf\config.json`, `voice.voiceLongPressShortcut` (held)
// and `voice.voiceShortcut` (tapped to start and to end). The format is private and was read from v1.2.0.15 (its settings
// program has the same factory keys): look again when Doubao changes it. What cannot be read is as a new Doubao has it.
import DSBase
import DSConfig
import DSRuntime
import Foundation
import PlatformWindows
import WinSDK

package struct DoubaoKeys: Equatable {
    package static let altRight = Key(name: "AltRight")!
    /// As a new Doubao has them. Empty: the person took the key away in Doubao.
    package var hold = [altRight], toggle = [altRight, .space]
    package var enabled = true
    /// Whether they also work while another input method is chosen (豆包设置里的「全局唤起语音」); nil when the file does not say.
    package var everywhere: Bool?

    package init() {}
    package init(_ file: some Sequence<UInt8>) {
        self.init()
        var bytes = Array(file)
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes.removeFirst(3) }
        guard let voice = (try? JSONValue.parse(bytes))?.fields?["voice"]?.fields else { return }
        hold = Self.keys(voice["voiceLongPressShortcut"], older: voice["voiceLongPressShortcutMode"]) ?? hold
        toggle = Self.keys(voice["voiceShortcut"], older: voice["voiceShortcutMode"]) ?? toggle
        enabled = voice["enableVoiceShortcut"]?.flag ?? true
        everywhere = voice["enableGlobalVoiceShortcut"]?.flag
    }
    /// What it is set to now; nil when Doubao is not installed.
    package static func current() -> DoubaoKeys? {
        guard WindowsDoubao.installed() != nil else { return nil }
        let roaming = ProcessInfo.processInfo.environment["APPDATA"] ?? ""
        return (try? Data(contentsOf: URL(fileURLWithPath: roaming + #"\DoubaoIme\conf\config.json"#))).map { DoubaoKeys($0) } ?? DoubaoKeys()
    }

    /// The keys the two voice actions press now (WindowsDesk), as `dsctl` writes them: what is set in DS Control, else Doubao's.
    package static func pressed(_ configuration: Configuration, doubao: DoubaoKeys?) -> (hold: String, toggle: String) {
        func show(_ keys: [Key]) -> String { CLIVoiceKeys.show(.init(chord: keys, source: .win), on: .win) }
        var hold = CLIVoiceKeys.show(configuration.macros["dictation"]), toggle = CLIVoiceKeys.show(configuration.macros["dictation_toggle"])
        if let doubao {
            if hold == "auto", !doubao.hold.isEmpty { hold = show(doubao.hold) }
            if toggle == show(DoubaoKeys().toggle), !doubao.toggle.isEmpty { toggle = show(doubao.toggle) }
        }
        return (hold, toggle)
    }

    /// The bits that say which side a modifier is on; the low four (Alt 1, Ctrl 2, Shift 4, Win 8) only repeat its kind.
    private static let modifiers = [(0x100, "ControlLeft"), (0x200, "ControlRight"), (0x400, "AltLeft"), (0x800, "AltRight"),
                                    (0x1000, "ShiftLeft"), (0x2000, "ShiftRight"), (0x4000, "SystemLeft"), (0x8000, "SystemRight")]
    /// Nil when it cannot be read.
    private static func keys(_ value: JSONValue?, older: JSONValue?) -> [Key]? {
        guard let fields = value?.fields else {
            // Before 1.x Doubao named its choices.
            switch older?.text {
            case "right_alt": return [altRight]
            case "right_alt_space": return [altRight, .space]
            case "left_ctrl_win": return [.controlLeft, .systemLeft]
            case "none": return []
            default: return nil
            }
        }
        guard let flags = number(fields["modifierFlags"]), let code = number(fields["keyCode"]) else { return nil }
        var keys = modifiers.filter { flags & $0.0 != 0 }.compactMap { Key(name: $0.1) }
        if keys.isEmpty, flags != 0 { return nil }
        if code != 0 {
            guard let key = key(virtual: code) else { return nil }
            keys.append(key)
        }
        return keys
    }
    private static func number(_ value: JSONValue?) -> Int? { if case .number(let text)? = value { Int(text) } else { nil } }
    private static func key(virtual code: Int) -> Key? {
        guard (1...0xFE).contains(code) else { return nil }
        let scan = Int(MapVirtualKeyW(UINT(code), 4))                               // MAPVK_VK_TO_VSC_EX
        return scan == 0 ? nil : KeyCatalog.rows.first { $0.win == scan }.flatMap { Key(name: $0.name) }
    }

    /// Doubao's window with the sound wave: there while it records.
    static var recording: Bool { "OimeVoiceWaveWindow".withCString(encodedAs: UTF16.self) { FindWindowW($0, nil) }.map { IsWindowVisible($0) } ?? false }
}

/// Why Doubao cannot be started from the controller, in words for the person.
package enum DoubaoHelp: String, Error, CaseIterable {
    /// Its shortcut is off, or has no key.
    case off
    /// It listens only while it is the chosen input method, and it did not start.
    case onlyItself
    /// It takes only a real keyboard's keys; DS Control's own needs usbip-win2.
    case noDriver
    /// That is installed, but the keyboard is not there (yet).
    case noKeyboard

    /// Before a press: nil when it can go out. `own`: keys the person chose in DS Control, nil when they are Doubao's.
    package static func before(own: [Key]?, doubao: [Key], enabled: Bool, driver: Bool, keyboard: Bool) -> DoubaoHelp? {
        if own == nil, !enabled || doubao.isEmpty { return .off }
        // Another program's keys: it may well take simulated ones.
        if let own, own != doubao { return nil }
        return keyboard ? nil : driver ? .noKeyboard : .noDriver
    }

    package func text(_ keys: [Key]) -> (title: String, text: String) {
        (L10n.of("app.desktopVoice.doubao", rawValue + ".title"),
         L10n.of("app.desktopVoice.doubao", rawValue + ".error", ["keys": keys.map(Self.label).joined(separator: "+")]))
    }
    private static func label(_ key: Key) -> String {
        switch key.name {
        case "AltLeft": L10n.t("key.leftOption.name")
        case "AltRight": L10n.t("key.rightOption.name")
        case "ControlLeft": L10n.t("key.leftControl.name")
        case "ControlRight": L10n.t("key.rightControl.name")
        case "ShiftLeft": L10n.t("key.leftShift.name")
        case "ShiftRight": L10n.t("key.rightShift.name")
        case "SystemLeft", "SystemRight": BridgeContract.keyLabels[.win]![.system]!
        case "Space": L10n.t("key.space.name")
        default: key.name.hasPrefix("Key") || key.name.hasPrefix("Digit") ? String(key.name.last!) : key.name
        }
    }
}
