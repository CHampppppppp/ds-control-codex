import CoreGraphics
import Foundation

/// The App's keyboard sender: what is sent is decided in DSRuntime's `KeyOutput`, and PlatformMac's `MacInjector` makes
/// the CGEvents (XP-108). This file keeps the App's own way of calling it, with macOS key codes and flags.
typealias KeyboardOutput = KeyOutput

extension KeyOutput {
    static func modifierFlag(for code: CGKeyCode) -> CGEventFlags? { KeyTable.modifierFlag(for: code) }

    /// `create` is asked for every event of a transaction before the first is posted; `post` is where they go.
    convenience init(configuration: Configuration = .builtIn, create: @escaping (CGKeyCode, Bool) -> CGEvent? = {
        CGEvent(keyboardEventSource: Desktop.source, virtualKey: $0, keyDown: $1)
    }, post: @escaping (CGEvent) throws -> Void = { LiveEvents.post($0) }) {
        self.init(configuration: configuration, injector: Desktop.injector(post: post),
                  makeable: { create(CGKeyCode($0.code), $1) != nil })
    }

    @discardableResult func send(code: CGKeyCode, flags: CGEventFlags = [], checkTarget: () -> Bool = { true }) -> Result {
        guard let key = DSConfig.Key(cgKeyCode: code) else { return .failure(partial: false, message: L10n.t("app.keyboardOutput.keyEvent.error")) }
        return send(key: key, modifiers: KeyModifiers(cgFlags: flags), checkTarget: checkTarget)
    }
    @discardableResult func send(keys: [CGKeyCode], checkTarget: () -> Bool = { true }) -> Result {
        let chord = keys.compactMap { DSConfig.Key(cgKeyCode: $0) }
        guard chord.count == keys.count else { return .failure(partial: false, message: L10n.t("app.keyboardOutput.chordEvent.error")) }
        return send(chord: chord, checkTarget: checkTarget)
    }
    @discardableResult func hold(owner: String, code: CGKeyCode, pressed: Bool, checkTarget: () -> Bool = { true }) -> Result {
        guard let key = DSConfig.Key(cgKeyCode: code) else { return .failure(partial: false, message: L10n.t("app.keyboardOutput.holdEvent.error")) }
        return hold(owner: owner, key: key, pressed: pressed, checkTarget: checkTarget)
    }
}

// MARK: - XP-104: neutral keys ↔ CGEvent codes
//
// The configuration names keys neutrally (`DSConfig.Key`, `KeyModifiers`); this App posts CGEvents. This is the one
// place that turns the one into the other, under the names the App and its tests always used (`KeyPlan.keys` /
// `.code` / `.flags`, `KeyPlan(keys:)`, `KeyPlan(code:flags:)`, `KeyTable.modifierFlag(for:)`,
// `KeyTable.plan(_:window:)`), so nothing else in the App changes. Every key the App sends has a macOS code: a
// configuration read on the Mac names only keys a Mac has, except a schema-2 key for another system (the Windows key),
// which has no code and is left out of `keys` (the platform skips a key its system does not have, design.md §4.1).
// It is in this file rather than one of its own because it needs CoreGraphics, and a new file importing it would be a
// new platform-import break (the rules' list only shrinks); this file already imports it.

extension DSConfig.Key {
    /// The macOS virtual key code.
    var cgKeyCode: CGKeyCode? { macCode.map { CGKeyCode($0) } }
    init?(cgKeyCode: CGKeyCode) { self.init(macCode: Int(cgKeyCode)) }
}

extension KeyModifiers {
    /// The same mapping `KeyTable.modifierFlag(for:)` had: ⌘ ⌃ ⌥ ⇧, Fn, Caps Lock; System (the Windows key) has none.
    var cgFlags: CGEventFlags {
        var flags = CGEventFlags()
        if contains(.primary) { flags.insert(.maskCommand) }
        if contains(.control) { flags.insert(.maskControl) }
        if contains(.alt) { flags.insert(.maskAlternate) }
        if contains(.shift) { flags.insert(.maskShift) }
        if contains(.fn) { flags.insert(.maskSecondaryFn) }
        if contains(.capsLock) { flags.insert(.maskAlphaShift) }
        return flags
    }
    init(cgFlags flags: CGEventFlags) {
        self = []
        if flags.contains(.maskCommand) { insert(.primary) }
        if flags.contains(.maskControl) { insert(.control) }
        if flags.contains(.maskAlternate) { insert(.alt) }
        if flags.contains(.maskShift) { insert(.shift) }
        if flags.contains(.maskSecondaryFn) { insert(.fn) }
        if flags.contains(.maskAlphaShift) { insert(.capsLock) }
    }
}

extension Configuration.KeyPlan {
    /// The keys in order as macOS key codes (a key with no macOS code is left out).
    var keys: [CGKeyCode] { chord.compactMap(\.cgKeyCode) }
    /// The plan as this Mac presses it (`keys(on: .mac)`: a chord set on Windows, translated); nil when a Mac has
    /// nothing for it, and then no key is sent.
    var onMac: Self? {
        guard let keys=keys(on: .mac)?.filter({ $0.cgKeyCode != nil }), !keys.isEmpty else { return nil }
        return Self(chord: keys, mode: mode)
    }
    var code: CGKeyCode { key.cgKeyCode ?? 0 }
    var flags: CGEventFlags { modifiers.cgFlags }
    init(keys: [CGKeyCode], mode: Mode = .tap) {
        self.init(chord: keys.compactMap { DSConfig.Key(cgKeyCode: $0) }, mode: mode)
    }
    /// ⌘ ⇧ ⌥ ⌃ in that order before `code`, as it always was (Fn and Caps Lock in `flags` add no key).
    init(code: CGKeyCode, flags: CGEventFlags, mode: Mode = .tap) {
        self.init(key: DSConfig.Key(cgKeyCode: code)!, modifiers: KeyModifiers(cgFlags: flags).subtracting([.fn, .capsLock]), mode: mode)
    }
}

extension KeyTable {
    static func modifierFlag(for code: CGKeyCode) -> CGEventFlags? {
        DSConfig.Key(cgKeyCode: code).flatMap(modifier(for:)).map(\.cgFlags)
    }
    static func plan(_ key: DeskKey, window: () -> (CGKeyCode, CGEventFlags)) -> (CGKeyCode, CGEventFlags) {
        let (main, held) = chord(for: key) {
            let (code, flags) = window()
            return (DSConfig.Key(cgKeyCode: code)!, KeyModifiers(cgFlags: flags))
        }
        return (main.cgKeyCode ?? 0, held.cgFlags)
    }
}

extension KeyTable.Shortcut {
    var key: (CGKeyCode, CGEventFlags) { (chord.0.cgKeyCode ?? 0, chord.1.cgFlags) }
}
