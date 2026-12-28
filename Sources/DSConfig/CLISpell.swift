import Foundation

/// AC-TEXT (redesign.md §二): the one ASCII spelling of every input, gesture, action and app. Replies print these and
/// commands read them, so whatever a reply shows can be copied back into a command. The internal names (`home`,
/// `leftStickUp`, `lsUp`, `touchpadQ1`, `l2Full`, `cmd_grave`) never reach the reader.
package enum CLISpell {
    // MARK: Inputs

    /// Spelling → internal id, in the order lists show them.
    package static let inputs: [(spelling: String, id: String)] = {
        var list: [(String, String)] = ["cross", "circle", "square", "triangle", "up", "down", "left", "right",
                                        "l1", "r1", "l2", "r2", "l3", "r3", "create", "options"].map { ($0, $0) }
        list += [("ps", "home"), ("touchpad", "touchpad"), ("touchpad-left", "touchpadLeft"), ("touchpad-right", "touchpadRight"),
                 ("touchpad-top-right", "touchpadQ1"), ("touchpad-top-left", "touchpadQ2"),
                 ("touchpad-bottom-left", "touchpadQ3"), ("touchpad-bottom-right", "touchpadQ4")]
        for (stick, short) in [("leftStick", "ls"), ("rightStick", "rs")] {
            for way in ["Up", "Down", "Left", "Right"] { list.append(("\(short)-\(way.lowercased())", stick + way)) }
        }
        for short in ["ls", "rs"] {
            for way in ["Up", "Down", "Left", "Right"] { list.append(("\(short)-\(way.lowercased())-full", short + way)) }
        }
        list += [("l2-full", "l2Full"), ("r2-full", "r2Full"), ("ls", "leftStick"), ("rs", "rightStick")]
        return list
    }()
    static let idOf = Dictionary(uniqueKeysWithValues: inputs.map { ($0.spelling, $0.id) })
    static let spellingOf = Dictionary(uniqueKeysWithValues: inputs.map { ($0.id, $0.spelling) })
    package static func spell(_ id: String) -> String { spellingOf[id] ?? id }
    package static func id(_ spelling: String) -> String? { idOf[spelling] }

    /// The buttons `keys` gives a row each, as internal ids.
    package static let buttons = ["cross", "circle", "square", "triangle", "up", "down", "left", "right", "l1", "r1", "l2", "r2",
                                  "l3", "r3", "create", "options", "home", "touchpad"]
    /// Words a gesture is written with; none of them is an input.
    package static let gestureWords: Set<String> = ["hold", "double", "then", "for"]

    // MARK: Gestures

    /// `cross`, `double cross`, `hold cross`, `hold l3+r3 for 1.0`, `l1+r1`, `hold l1 then cross`,
    /// `hold l1+l2 then right left` → the input pattern. The shape is checked here; whether it may be bound is the
    /// validator's.
    package static func gesture(_ words: [String]) throws -> Bindings.Trigger {
        guard let first = words.first else { throw CLIProblem.usage("bind") }
        func ids(_ word: String) throws -> [String] {
            let parts = word == "+" ? [word] : word.split(separator: "+", omittingEmptySubsequences: false).map(String.init)
            return try parts.map { part in
                if let id = idOf[part] { return id }
                throw CLIProblem.noInput(part)
            }
        }
        func shape(_ text: String, _ hint: String) throws -> Bindings.Trigger {
            guard let trigger = Bindings.Trigger(text) else {
                throw CLIProblem("BAD_INPUT", subject: words.joined(separator: " "), [
                    L10n.t("cli.gesture.bad.error", ["input": words.joined(separator: " ")]), hint])
            }
            return trigger
        }
        switch first {
        case "double":
            guard words.count == 2, let one = try ids(words[1]).first, try ids(words[1]).count == 1 else {
                throw CLIProblem("BAD_INPUT", subject: words.joined(separator: " "), [L10n.t("cli.gesture.double.error")])
            }
            return try shape("double:" + one, L10n.t("cli.gesture.double.hint"))
        case "hold":
            let rest = Array(words.dropFirst())
            if let then = rest.firstIndex(of: "then") {
                let held = Array(rest[..<then]), steps = Array(rest[(then + 1)...])
                guard held.count == 1, !steps.isEmpty else {
                    throw CLIProblem("BAD_INPUT", subject: words.joined(separator: " "), [L10n.t("cli.gesture.then.error"), L10n.t("cli.gesture.then.hint")])
                }
                let prefix = try ids(held[0]), presses = try steps.flatMap { word -> [String] in
                    let found = try ids(word)
                    guard found.count == 1 else { throw CLIProblem("BAD_INPUT", subject: word, [L10n.t("cli.gesture.thenChord.error", ["input": word])]) }
                    return found
                }
                return try shape("seq:" + prefix.joined(separator: "+") + ">" + presses.joined(separator: ","), L10n.t("cli.gesture.then.hint"))
            }
            if let at = rest.firstIndex(of: "for") {
                guard at == 1, rest.count == 3 else {
                    throw CLIProblem("BAD_INPUT", subject: words.joined(separator: " "), [L10n.t("cli.gesture.for.error"), L10n.t("cli.gesture.for.hint")])
                }
                guard let seconds = Double(rest[2]), Bindings.Trigger.holdSeconds.contains(seconds), (seconds * 10).rounded() == seconds * 10 else {
                    throw CLIProblem("BAD_VALUE", subject: rest[2], [L10n.t("cli.gesture.seconds.error", ["value": rest[2]]), L10n.t("cli.gesture.for.hint")])
                }
                return try shape("hold:" + (try ids(rest[0])).joined(separator: "+") + "@" + String(format: "%.1f", seconds), L10n.t("cli.gesture.for.hint"))
            }
            guard rest.count == 1 else {
                throw CLIProblem("BAD_INPUT", subject: words.joined(separator: " "), [L10n.t("cli.gesture.hold.error"), L10n.t("cli.gesture.for.hint")])
            }
            return try shape("hold:" + (try ids(rest[0])).joined(separator: "+"), L10n.t("cli.gesture.for.hint"))
        default:
            guard words.count == 1 else {
                throw CLIProblem("BAD_INPUT", subject: words.joined(separator: " "), [L10n.t("cli.gesture.words.error", ["input": words.joined(separator: " ")]),
                                                                                     L10n.t("cli.gesture.words.hint")])
            }
            let found = try ids(first)
            if found.count == 1 { return Bindings.Trigger(.tap, found) }
            return try shape("chord:" + found.joined(separator: "+"), L10n.t("cli.gesture.chord.hint"))
        }
    }

    /// An input pattern as it is written.
    package static func phrase(_ trigger: Bindings.Trigger) -> String {
        let names = trigger.inputs.map(spell)
        switch trigger.gesture {
        case .tap: return names.first ?? ""
        case .double: return "double " + (names.first ?? "")
        case .chord: return names.joined(separator: "+")
        case .hold: return "hold " + names.joined(separator: "+") + (trigger.seconds.map { " for " + String(format: "%.1f", $0) } ?? "")
        case .seq: return "hold " + trigger.prefix.map(spell).joined(separator: "+") + " then " + names.joined(separator: " ")
        }
    }

    /// Every input a pattern involves (held first, then pressed).
    package static func involved(_ trigger: Bindings.Trigger) -> [String] { trigger.prefix + trigger.inputs }

    // MARK: Actions

    /// Spelling → built-in action, in the order `dsctl actions` lists them. `off` is "does nothing".
    package static let actions: [(spelling: String, action: Configuration.Action)] = [
        ("off", .none), ("left-click", .mouse_left), ("right-click", .mouse_right), ("middle-click", .mouse_middle),
        ("return", .return), ("new-line", .shift_return), ("backspace", .backspace), ("tab", .tab), ("shift-tab", .shift_tab),
        ("escape", .escape), ("space", .space), ("arrow-up", .arrow_up), ("arrow-down", .arrow_down), ("arrow-left", .arrow_left),
        ("arrow-right", .arrow_right), ("switch-window", .cmd_grave), ("switch-app", .cmd_tab),
        ("copy", .copy), ("paste", .paste), ("cut", .cut), ("undo", .undo), ("redo", .redo), ("select-all", .selectAll),
        ("save", .save), ("interrupt", .interrupt), ("zoom-in", .zoomIn), ("zoom-out", .zoomOut), ("reset-zoom", .reset),
        ("type-slash", .slash), ("type-at", .at), ("dictation-hold", .dictation), ("dictation-toggle", .dictation_toggle),
        ("snap-memo", .memo_record), ("keyboard-toggle", .keyboard_toggle), ("aida", .aida_toggle), ("hop", .handoff), ("computers", .computers),
        ("play-pause", .media_play), ("next-track", .media_next), ("previous-track", .media_prev), ("volume-up", .volume_up),
        ("volume-down", .volume_down), ("mute", .volume_mute), ("capture-screen", .screenshot_full), ("capture-area", .screenshot_area),
        ("ui-up", .pad_up), ("ui-down", .pad_down), ("ui-left", .pad_left), ("ui-right", .pad_right), ("ui-confirm", .pad_confirm),
        ("ui-back", .pad_back), ("ui-primary", .pad_primary), ("ui-more", .pad_options), ("ui-previous-tab", .pad_prevTab),
        ("ui-next-tab", .pad_nextTab), ("ui-previous-section", .pad_prevSection), ("ui-next-section", .pad_nextSection),
        ("ui-home", .pad_home), ("ui-move-focus", .pad_move), ("ui-scroll", .pad_scroll),
        ("pad-lock", .system_desktop), ("stick-lock", .system_sticks), ("return-safety", .system_returnArm),
        ("show-app", .system_showApp), ("reach", .system_webHints),
    ]
    /// NAMES (maintainer 12-09): the spellings before the core functions got one name each. Still read, so an Agent's
    /// older commands keep working; never written or listed.
    package static let actionAliases: [String: Configuration.Action] = [
        "memo-record": .memo_record, "other-mac": .handoff, "desktop-control": .system_desktop,
        "arm-return": .system_returnArm, "web-pick": .system_webHints,
    ]
    static let actionOf = Dictionary(uniqueKeysWithValues: actions.map { ($0.spelling, $0.action.rawValue) })
        .merging(actionAliases.mapValues(\.rawValue)) { current, _ in current }
    static let actionSpelling = Dictionary(uniqueKeysWithValues: actions.map { ($0.action.rawValue, $0.spelling) })
    package static func spell(_ action: Configuration.Action) -> String? { actionSpelling[action.rawValue] }
    package static func action(_ spelling: String) -> Configuration.Action? { actionOf[spelling].flatMap(Configuration.Action.init(rawValue:)) }

    /// The words that start an action in `bind`. `wheel` is the old word for `loadout` (NAMES 12-09), still read.
    package static let actionWords = ["action", "keys", "type", "open", "macro", "loadout", "wheel"]

    /// What a command asked a button to do, before it is a configuration value.
    package enum ActionSpec: Equatable {
        case builtIn(Configuration.Action)
        case keys([Int])
        case text(String)
        case open(String)
        /// A user macro by its handle or its name (resolved against the configuration).
        case macro(String)
        case wheel(String)
    }

    /// `action paste`, `keys cmd+shift+[`, `type hello`, `open https://…`, `macro 打开 PR`, `loadout main`.
    package static func actionSpec(_ words: [String]) throws -> ActionSpec {
        guard let kind = words.first else { throw CLIProblem.usage("bind") }
        let rest = Array(words.dropFirst()), joined = rest.joined(separator: " ")
        guard !rest.isEmpty else { throw CLIProblem("USAGE", subject: kind, [L10n.t("cli.action.missing.error", ["kind": kind]), L10n.t("cli.action.forms.hint")]) }
        switch kind {
        case "action":
            guard rest.count == 1 else { throw CLIProblem("BAD_INPUT", subject: joined, [L10n.t("cli.action.oneWord.error", ["kind": kind])]) }
            if let action = action(rest[0]) { return .builtIn(action) }
            throw CLIProblem.noAction(rest[0])
        case "keys":
            guard rest.count == 1 else { throw CLIProblem("BAD_INPUT", subject: joined, [L10n.t("cli.action.keysSpaces.error"), L10n.t("cli.action.keys.hint")]) }
            switch keys(rest[0]) {
            case .success(let codes): return .keys(codes)
            case .failure(let unknown) where unknown.token.isEmpty:
                throw CLIProblem("NO_KEY", subject: rest[0], [L10n.t("cli.action.emptyKey.error", ["keys": rest[0]]),
                                                             L10n.t("cli.action.plusKey.hint"), L10n.t("cli.action.keyboard.hint")])
            case .failure(let unknown):
                let near = keyName(near: unknown.token)
                throw CLIProblem("NO_KEY", subject: unknown.token, [L10n.t("cli.action.noKey.error", ["key": unknown.token])]
                                 + (near.map { [L10n.t("cli.nearest.hint", ["name": $0])] } ?? []) + [L10n.t("cli.action.keyboard.hint")])
            }
        case "type":
            guard KeyTable.validText(joined) else { throw CLIProblem("BAD_VALUE", subject: kind, [L10n.t("cli.action.text.error")]) }
            return .text(joined)
        case "open":
            // An app by its name, as `--app` takes it: a packaged app on Windows has no file to name.
            if let app = InstalledApps.named(joined) { return .open(app.id) }
            guard KeyTable.validOpen(joined) else { throw CLIProblem("BAD_VALUE", subject: joined, [L10n.t("cli.action.open.error", ["target": joined])]) }
            return .open(joined)
        case "macro": return .macro(joined)
        case "loadout", "wheel":
            guard rest.count == 1, Configuration.Action.validWheelName(rest[0]) else {
                throw CLIProblem("BAD_VALUE", subject: joined, [L10n.t("cli.action.wheel.error", ["name": joined])])
            }
            return .wheel(rest[0])
        default:
            throw CLIProblem("USAGE", subject: kind, [L10n.t("cli.action.kind.error", ["kind": kind]), L10n.t("cli.action.forms.hint")])
        }
    }

    // MARK: Macros

    /// A user macro's ASCII handle: its name when that is a plain ASCII word, else `m-` and 4 hex digits of the
    /// name's hash (6 when two would clash). Stable while the name stays, so a terminal that can't show Chinese can
    /// still name every macro.
    package static func handles(_ names: [String]) -> [String: String] {
        var out: [String: String] = [:], taken = Set<String>()
        for name in names.sorted() where name.range(of: "^[a-z0-9][a-z0-9-]{0,39}$", options: .regularExpression) != nil {
            out[name] = name; taken.insert(name)
        }
        for name in names.sorted() where out[name] == nil {
            let hash = CanonicalJSON.hash(name)
            var handle = "m-" + hash.prefix(4)
            if taken.contains(handle) { handle = "m-" + hash.prefix(6) }
            out[name] = handle; taken.insert(handle)
        }
        return out
    }
    /// The user macros (names without `user:`), with their handles.
    package static func macroHandles(_ configuration: Configuration) -> [String: String] {
        handles(userMacros(configuration))
    }
    package static func userMacros(_ configuration: Configuration) -> [String] {
        (Array(configuration.macros.keys) + Array(configuration.sequences.keys)).filter { $0.hasPrefix("user:") }.map { String($0.dropFirst(5)) }.sorted()
    }
    /// A macro named by its handle or its exact name → its name; refused with the nearest when there is none.
    package static func macro(_ text: String, in configuration: Configuration) throws -> String {
        let handles = macroHandles(configuration)
        if handles[text] != nil { return text }
        if let (name, _) = handles.first(where: { $0.value == text }) { return name }
        // A name found is shown with its handle (`m-3fa2 打开 PR`), so it can be typed.
        let near = nearest(text, in: Array(handles.keys) + Array(handles.values)).map { found in
            handles[found].map { $0 == found ? found : $0 + " " + found } ?? found
        }
        throw CLIProblem("NO_MACRO", subject: text, [L10n.t("cli.macro.none.error", ["name": text])]
                         + (near.map { [L10n.t("cli.nearest.hint", ["name": $0])] } ?? []) + [L10n.t("cli.macro.list.hint")])
    }

    // MARK: Apps

    /// Global, or one app's Profile.
    package struct App: Equatable {
        package var id: String?
        package var name: String
        package static let global = App(id: nil, name: "Global")
        package var isGlobal: Bool { id == nil }
        /// What a reply calls it: `Global`, or the app's name.
        package var label: String { name }
        /// How a command names it: `--app global`, `--app "Google Chrome"`.
        package var option: String { id == nil ? "--app global" : "--app " + quoted(name) }
    }
    package static func appName(_ id: String) -> String {
        if id == Configuration.selfApp { return "DS Control" }
        return InstalledApps.name(id)
    }
    /// The apps here, each under the id its settings have (Windows knows a program by several names: `InstalledApps.App.names`),
    /// then those of `keys` that are not here.
    static func apps(named keys: [String]) -> [(id: String, name: String)] {
        var out: [(id: String, name: String)] = [], seen: Set<String> = []
        for app in InstalledApps.all {
            let id = AppRef.key(for: app.names, in: keys) ?? app.id
            if seen.insert(id).inserted { out.append((id, app.name)) }
        }
        for id in keys where seen.insert(id).inserted { out.append((id, appName(id))) }
        return out
    }
    /// `global`, an app's exact name or its bundle id; on Windows also its program (`chrome.exe`, a path).
    /// `chrome` is refused with `Did you mean: Google Chrome (com.google.Chrome)?`: a near guess would put a button on the wrong app.
    package static func app(_ text: String?, in configuration: Configuration) throws -> App {
        guard let text, !text.isEmpty else { return .global }
        if text.lowercased() == "global" { return .global }
        // An app with a Profile, its own light colour (AC-COVER B6) or on the hand-back list (B8) is known even when this Mac lacks it.
        var known = apps(named: configuration.apps.keys.sorted() + configuration.light.apps.keys.sorted() + configuration.handBack.keys.sorted())
        if !known.contains(where: { $0.id == Configuration.selfApp }) { known.append((Configuration.selfApp, "DS Control")) }
        if let found = known.first(where: { $0.id == text }) ?? known.first(where: { $0.id.lowercased() == text.lowercased() }) {
            return App(id: found.id, name: found.id == Configuration.selfApp ? "DS Control" : found.name)
        }
        var named = known.filter { $0.name.lowercased() == text.lowercased() }
        if named.isEmpty { named = known.filter { InstalledApps.isCalled(text, $0.id) } }
        if named.count == 1 { return App(id: named[0].id, name: named[0].name) }
        if named.count > 1 {
            throw CLIProblem("NO_APP", subject: text, [L10n.t("cli.app.several.error", ["app": text])]
                             + named.map { "  " + $0.name + " (" + $0.id + ")" } + [L10n.t("cli.app.byId.hint")])
        }
        let lower = text.lowercased()
        var near = known.filter { $0.name.lowercased().contains(lower) || $0.id.lowercased().contains(lower) }
        if near.isEmpty, let best = nearest(text, in: known.map(\.name)) { near = known.filter { $0.name == best } }
        let guesses = near.sorted { $0.name < $1.name }.prefix(3).map { $0.name + " (" + $0.id + ")" }
        throw CLIProblem("NO_APP", subject: text, [L10n.t("cli.app.none.error", ["app": text])]
                         + (guesses.isEmpty ? [] : [L10n.t("cli.app.didYouMean.hint", ["apps": guesses.joined(separator: " · ")])])
                         + [L10n.t("cli.app.search.hint")])
    }

    // MARK: Words

    /// A value as a command takes it, safe to paste into zsh or bash: bare when every character is plain, else in
    /// single quotes (nothing inside them is special), else in double quotes with `"`, `\`, `$` and the backtick escaped.
    package static func quoted(_ text: String) -> String {
        if !text.isEmpty, text.range(of: #"^[A-Za-z0-9_.,:/@+=%-]+$"#, options: .regularExpression) != nil { return text }
        if !text.contains("'") { return "'" + text + "'" }
        var out = ""
        for ch in text { if "\"\\$`".contains(ch) { out.append("\\") }; out.append(ch) }
        return "\"" + out + "\""
    }

    /// Key names as `dsctl keyboard` lists them, one spelling each (no aliases, no codes).
    static let keyCodes: [String: Int] = Dictionary(KeyNames.byCode.map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
    /// `cmd+shift+[` → key codes. `keypad+` is a key, so `cmd+keypad+` is two keys.
    static func keys(_ text: String) -> Result<[Int], KeyNames.Unknown> {
        let parts = text.components(separatedBy: "+")
        var out: [Int] = [], i = 0
        while i < parts.count {
            var token = parts[i]
            if token == "keypad", i + 1 < parts.count, parts[i + 1].isEmpty { token = "keypad+"; i += 1 }
            // Key names are all lower case: `CMD` is `cmd` (audit 11-30). An empty part (`cmd+shift+]+`) is unknown, never guessed.
            guard let code = keyCodes[token] ?? keyCodes[token.lowercased()] else { return .failure(KeyNames.Unknown(token: token)) }
            out.append(code); i += 1
        }
        return out.isEmpty ? .failure(KeyNames.Unknown(token: text)) : .success(out)
    }
    /// The one spelling of a key written another way (`command` → `cmd`, `Esc` → `escape`).
    static func keyName(near token: String) -> String? {
        if let code = keyCodes[token.lowercased()] ?? KeyNames.aliases[token.lowercased()] ?? Int(token) { return KeyNames.byCode[code] }
        return nearest(token, in: Array(keyCodes.keys))
    }

    /// The closest name: the same ignoring case, then the smallest edit distance (at most a third of the name).
    package static func nearest(_ name: String, in names: [String]) -> String? { ToolSugar.nearest(name, in: names) }
}
