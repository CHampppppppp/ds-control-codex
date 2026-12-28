// What the keyboard is sent, as intents (XP-108). This is the App's `KeyboardOutput`, statement for statement, with
// its CGEvents replaced by neutral key strokes and its posting by an `InputInjector`: the same bounded transactions,
// the same order of presses and releases, the same things kept ready before anything is sent, the same failures
// under the same words. Only strokes this sender owns are released.
//
// What changed with the form: a stroke can always be made unless this system has no such key (the "event could not
// be made" failures now mean that); a key is the configuration's `Key`, not a macOS code.

import Foundation
import DSBase
import DSConfig
import PAL

package final class KeyOutput {
    package typealias Shortcut = KeyTable.Shortcut
    package typealias Symbol = KeyTable.Symbol
    package enum Result: Equatable {
        case success, dryRun
        case failure(partial: Bool, message: String)
    }

    /// One key event before it is sent. A class, as the event it replaces was: a kept release is changed later
    /// (which modifiers it reports) by whoever holds it.
    private final class Stroke {
        let key: InputKey
        let down: Bool
        var modifiers: InputModifiers = []
        var report: KeyReport = .key
        /// Set on a text stroke: the characters the press carries (the release carries none).
        var text: String?
        let isText: Bool
        init(key: InputKey, down: Bool, isText: Bool = false) { self.key = key; self.down = down; self.isText = isText }
        var intent: InputIntent {
            isText ? .text(text ?? "", down: down) : .key(key, down: down, modifiers: modifiers, report: report)
        }
    }

    /// The modifier a key holds down, as an event reports it; nil for a key that is not a modifier.
    package static func modifier(for key: Key) -> InputModifiers? {
        KeyTable.modifier(for: key).map { InputModifiers(rawValue: $0.rawValue) }
    }
    /// This system's code for a key; nil when it has no such key.
    package static func systemKey(_ key: Key) -> InputKey? {
        (Runtime.windows ? key.windowsScanCode : key.macCode).map { InputKey(name: key.name, code: UInt16($0)) }
    }
    /// The keys a plan presses here (`KeyPlan.keys(on:)`: a chord written on the other system as this one does the
    /// same); none when this system has nothing for it, which `send(chord:)` refuses with its own words.
    package static func keys(of plan: Configuration.KeyPlan) -> [Key] { plan.keys()?.filter { systemKey($0) != nil } ?? [] }
    package static func validText(_ text: String) -> Bool { KeyTable.validText(text) }
    /// The key a text stroke names: none, and the code the App has always used for it.
    private static let textKey = InputKey(name: "", code: 0)

    package var dryRun = false
    /// The system whose shortcuts a plan is pressed as (`KeyPlan.keys(on:)`); tests of a Mac's keys say `.mac`.
    package var system: KeyCatalog.System = .current
    /// What is held while the system's application switcher is open: ⌘ on macOS, Alt on Windows (there Ctrl+Tab
    /// belongs to the application in front).
    package var switcher: KeyModifiers = Runtime.windows ? .alt : .primary
    private var switcherKey: Key { switcher == .alt ? .altLeft : .primaryLeft }
    private var switcherHeld: InputModifiers { InputModifiers(rawValue: switcher.rawValue) }
    /// Where the dry run says what it would have sent.
    package var log: (String) -> Void = { print($0) }
    private let injector: any InputInjector
    private let resolve: (Key) -> InputKey?
    /// Whether the system can make the event of a stroke (its key and whether it is a press), asked for the whole
    /// transaction before any of it is sent: what cannot be made is refused with nothing out.
    private let makeable: (InputKey, Bool) -> Bool
    private var pending: Stroke?
    private var commandUp: Stroke?
    private var chordUps: [(key: Key, event: Stroke)] = []
    private var heldUps: [String: Stroke] = [:]
    private var selecting = false
    private var configurationProvider: () -> Configuration
    private var configuration: Configuration { configurationProvider() }
    package func useConfiguration(_ provider: @escaping () -> Configuration) { configurationProvider = provider }
    package private(set) var cleanupFailed = false
    package var holdOwners: Set<String> { Set(heldUps.keys) }

    package init(configuration: Configuration = .builtIn, injector: any InputInjector, resolve: @escaping (Key) -> InputKey? = KeyOutput.systemKey,
                 makeable: @escaping (InputKey, Bool) -> Bool = { _, _ in true }) {
        self.configurationProvider = { configuration }; self.injector = injector; self.resolve = resolve; self.makeable = makeable
    }

    private func create(_ key: Key, _ down: Bool) -> Stroke? {
        resolve(key).flatMap { makeable($0, down) ? Stroke(key: $0, down: down) : nil }
    }
    private func post(_ stroke: Stroke) throws { try injector.submit([stroke.intent]) }

    private func pair(key: Key, modifiers: InputModifiers) -> (Stroke, Stroke)? {
        guard let down = create(key, true), let up = create(key, false) else { return nil }
        down.modifiers = modifiers; up.modifiers = []
        return (down, up)
    }
    private func pair(text: String) -> (Stroke, Stroke)? {
        guard makeable(Self.textKey, true), makeable(Self.textKey, false) else { return nil }
        let down = Stroke(key: Self.textKey, down: true, isText: true), up = Stroke(key: Self.textKey, down: false, isText: true)
        down.text = text
        return (down, up)
    }

    @discardableResult package func send(_ shortcut: Shortcut) -> Result {
        send(plan: configuration.macros[shortcut.rawValue]!)
    }
    @discardableResult package func send(_ symbol: Symbol, checkTarget: () -> Bool = { true }) -> Result {
        send(text: symbol == .slash ? configuration.slashText : configuration.atText, checkTarget: checkTarget)
    }
    /// Build the whole transaction first. A failure never queues a later Return.
    @discardableResult package func confirmReturn(checkTarget: () -> Bool) -> Result {
        guard let enter = pair(key: .enter, modifiers: []) else { return .failure(partial: false, message: L10n.t("app.keyboardOutput.confirmEvent.error")) }
        return perform([enter], checkTarget: checkTarget)
    }
    private func failure(_ message: String) -> Result {
        .failure(partial: pending != nil || commandUp != nil, message: message)
    }
    /// Ordinary transactions cannot overlap a persistent modifier or failed cleanup.
    package var ready: Bool { pending == nil && commandUp == nil && chordUps.isEmpty && !cleanupFailed }

    @discardableResult package func hold(owner: String, key: Key = Key(macCode: 0)!, pressed: Bool, checkTarget: () -> Bool = { true }) -> Result {
        if dryRun { return .dryRun }
        if !pressed {
            guard let up = heldUps[owner] else { return .success }
            do { try post(up); heldUps[owner] = nil; return .success }
            catch { cleanupFailed = true; return .failure(partial: true, message: L10n.t("app.keyboardOutput.holdRelease.error")) }
        }
        guard ready else { return .failure(partial: true, message: L10n.t("app.keyboardOutput.holdBlocked.error")) }
        if heldUps[owner] != nil { return .success }
        guard let down = create(key, true), let up = create(key, false) else { return .failure(partial: false, message: L10n.t("app.keyboardOutput.holdEvent.error")) }
        if let modifier = Self.modifier(for: key) { down.report = .modifierChange; up.report = .modifierChange; down.modifiers = modifier; up.modifiers = [] }
        else { down.modifiers = []; up.modifiers = [] }
        guard checkTarget() else { return .failure(partial: false, message: L10n.t("app.keyboardOutput.holdTarget.error")) }
        heldUps[owner] = up
        do { try post(down); return .success }
        catch { flush(); return .failure(partial: true, message: L10n.t("app.keyboardOutput.holdPress.error")) }
    }

    @discardableResult package func beginSwitch() -> Result {
        if dryRun { return .dryRun }
        guard ready else { return failure(L10n.t("app.keyboardOutput.outputBlocked.error")) }
        // Construct every required release before crossing any OS posting boundary.
        guard let down = create(switcherKey, true), let up = create(switcherKey, false),
              let tab = pair(key: .tab, modifiers: switcherHeld) else { return failure(L10n.t("app.keyboardOutput.switchEvent.error")) }
        down.modifiers = switcherHeld; up.modifiers = []
        commandUp = up; selecting = true
        do {
            try post(down)
            try switchPair(tab)
            return .success
        } catch { selecting = false; flush(); return failure(L10n.t("app.keyboardOutput.switchSend.error")) }
    }
    private func switchPair(_ pair: (Stroke, Stroke)) throws {
        // Tab/Esc up must preserve the switcher's modifier, and remove this step's temporary Shift.
        pair.1.modifiers = switcherHeld
        pending = pair.1
        try post(pair.0); try post(pair.1); pending = nil
    }
    @discardableResult package func stepSwitch(left: Bool) -> Result {
        if dryRun { return .dryRun }
        guard selecting, commandUp != nil, !cleanupFailed, pending == nil else { return failure(L10n.t("app.keyboardOutput.switchNotHeld.error")) }
        guard let tab = pair(key: .tab, modifiers: left ? [switcherHeld, .shift] : switcherHeld) else {
            selecting = false; flush(); return failure(L10n.t("app.keyboardOutput.stepEvent.error"))
        }
        do { try switchPair(tab); return .success }
        catch { selecting = false; flush(); return failure(L10n.t("app.keyboardOutput.stepFailed.error")) }
    }
    @discardableResult package func finishSwitch(cancel: Bool) -> Result {
        if dryRun { return .dryRun }
        let wasSelecting = selecting
        selecting = false
        var failed = false
        if cancel, wasSelecting, !cleanupFailed, pending == nil, commandUp != nil {
            if let esc = pair(key: .escape, modifiers: switcherHeld) {
                do { try switchPair(esc) } catch { failed = true }
            } else { failed = true }
        }
        flush()
        return failed || cleanupFailed ? failure(L10n.t("app.keyboardOutput.cancelRelease.error")) : .success
    }

    @discardableResult package func send(key: Key, modifiers: KeyModifiers = [], checkTarget: () -> Bool = { true }) -> Result {
        guard let events = pair(key: key, modifiers: InputModifiers(rawValue: modifiers.rawValue)) else {
            return .failure(partial: false, message: L10n.t("app.keyboardOutput.keyEvent.error"))
        }
        return perform([events], checkTarget: checkTarget)
    }
    /// A plan's chord as this system presses it; refused with its own words when this system has nothing for it.
    @discardableResult package func send(plan: Configuration.KeyPlan, checkTarget: () -> Bool = { true }) -> Result {
        guard let keys = plan.keys(on: system) else { return .failure(partial: false, message: L10n.t("app.keyboardOutput.chordElsewhere.error")) }
        return send(chord: keys.filter { resolve($0) != nil }, checkTarget: checkTarget)
    }
    @discardableResult package func send(chord keys: [Key], checkTarget: () -> Bool = { true }) -> Result {
        guard !keys.isEmpty else { return .failure(partial: false, message: L10n.t("app.keyboardOutput.chordEmpty.error")) }
        if dryRun { log("  [dry-run] chord \(keys.map(\.name).joined(separator: "+")); not sent"); return .dryRun }
        guard ready else { return .failure(partial: true, message: L10n.t("app.keyboardOutput.chordBlocked.error")) }
        var events: [(Key, Stroke, Stroke)] = []
        let ordered = keys.filter { Self.modifier(for: $0) != nil } + keys.filter { Self.modifier(for: $0) == nil }
        for key in ordered {
            guard let down = create(key, true), let up = create(key, false) else { return .failure(partial: false, message: L10n.t("app.keyboardOutput.chordEvent.error")) }
            if Self.modifier(for: key) != nil { down.report = .modifierChange; up.report = .modifierChange }
            events.append((key, down, up))
        }
        var failure: String?
        for (key, down, up) in events {
            guard checkTarget() else { failure = L10n.t("app.keyboardOutput.chordTarget.error"); break }
            chordUps.append((key, up))
            down.modifiers = chordUps.reduce(into: InputModifiers()) { held, item in
                if let modifier = Self.modifier(for: item.key) { held.insert(modifier) }
            }
            do { try post(down) } catch { failure = L10n.t("app.keyboardOutput.chordPress.error"); break }
        }
        releaseChord()
        if let failure { return .failure(partial: true, message: failure) }
        return chordUps.isEmpty ? .success : .failure(partial: true, message: L10n.t("app.keyboardOutput.chordRelease.error"))
    }
    private func releaseChord() {
        for index in chordUps.indices.reversed() {
            let item = chordUps[index]
            let remaining = chordUps.enumerated().filter { $0.offset != index }.map { $0.element.key }
            item.event.modifiers = remaining.reduce(into: InputModifiers()) { held, key in
                if let modifier = Self.modifier(for: key) { held.insert(modifier) }
            }
            do { try post(item.event); chordUps.remove(at: index) } catch { cleanupFailed = true }
        }
        cleanupFailed = pending != nil || commandUp != nil || !chordUps.isEmpty
    }

    /// `checked` false: any length, no empty or control-character check (the Agent's text, split into lines by its
    /// caller); the chunks are the same.
    @discardableResult package func send(text: String, checked: Bool = true, checkTarget: () -> Bool) -> Result {
        guard !checked || Self.validText(text) else { return .failure(partial: false, message: L10n.t("app.keyboardOutput.textInvalid.error")) }
        let units = Array(text.utf16)
        var events: [(Stroke, Stroke)] = []; var start = 0
        while start < units.count {
            var end = min(start + 20, units.count)
            if end < units.count, (0xD800...0xDBFF).contains(units[end - 1]) { end -= 1 }
            guard let stroke = pair(text: String(decoding: units[start..<end], as: UTF16.self)) else {
                return .failure(partial: false, message: L10n.t("app.keyboardOutput.unicodeEvent.error"))
            }
            events.append(stroke); start = end
        }
        return perform(events, checkTarget: checkTarget)
    }
    private func perform(_ events: [(Stroke, Stroke)], checkTarget: () -> Bool) -> Result {
        if dryRun { log("  [dry-run] keyboard plan: \(events.count) down/up pairs; not sent"); return .dryRun }
        guard ready else { return .failure(partial: true, message: L10n.t("app.keyboardOutput.textBlocked.error")) }
        cleanupFailed = false
        var partial = false
        defer { flushTransient() }
        for (down, up) in events {
            guard checkTarget() else { return .failure(partial: partial, message: L10n.t("app.keyboardOutput.textTarget.error")) }
            // Retain a ready, clean release before crossing the fallible OS boundary.
            pending = up; partial = true
            do {
                try post(down); try post(up); pending = nil
            } catch { return .failure(partial: true, message: L10n.t("app.keyboardOutput.textSend.error")) }
        }
        return .success
    }
    private func flushTransient() {
        selecting = false
        releaseChord()
        if let up = pending {
            up.modifiers = commandUp == nil ? [] : .primary
            do { try post(up); pending = nil } catch { }
        }
        // Still attempt the switcher's release if the ordinary one failed. Keep that ordinary release
        // but strip the modifier on later retries once it has actually been released.
        if let up = commandUp {
            do { try post(up); commandUp = nil } catch { }
        }
        cleanupFailed = pending != nil || commandUp != nil || !chordUps.isEmpty || cleanupFailed
    }
    package func flush() {
        // A flush ends all ownership, including uncertain downs. Never replay business events.
        flushTransient()
        for (owner, up) in heldUps {
            do { try post(up); heldUps[owner] = nil } catch { cleanupFailed = true }
        }
        cleanupFailed = pending != nil || commandUp != nil || !chordUps.isEmpty || !heldUps.isEmpty
    }
}
