import Foundation

/// The keys the two voice actions send (`macros.dictation`, held; `macros.dictation_toggle`, tapped to start and to end) as
/// `dsctl set dictation-hold-key` / `dictation-toggle-key` read and write them (2026-12-23: the user looks up the key in
/// their input method and tells their Agent). Written with this computer's names; the other system's keys stay.
package enum CLIVoiceKeys {
    /// The names of a PC keyboard; the rest is as `dsctl keyboard` lists it.
    private static let pc: [(name: String, key: String)] = [
        ("alt", "AltLeft"), ("rightalt", "AltRight"), ("ctrl", "ControlLeft"), ("rightctrl", "ControlRight"),
        ("shift", "ShiftLeft"), ("rightshift", "ShiftRight"), ("win", "SystemLeft"), ("rightwin", "SystemRight"),
    ]
    private static let more = ["leftalt": "AltLeft", "leftctrl": "ControlLeft", "leftshift": "ShiftLeft", "leftwin": "SystemLeft", "windows": "SystemLeft"]

    /// `rightalt+space`; a name may also be spelled `right-alt` or `right_alt`. Nil in `.failure` names the part not known.
    package static func parse(_ text: String, on system: KeyCatalog.System = .current) -> Result<[Key], KeyNames.Unknown> {
        var keys: [Key] = []
        for part in text.lowercased().components(separatedBy: "+") {
            let plain = part.count > 1 ? part.replacingOccurrences(of: "-", with: "").replacingOccurrences(of: "_", with: "") : part
            let named = system == .win ? (pc.first { $0.name == plain }?.key ?? more[plain]).flatMap { Key(name: $0) }
                : ["leftoption": Key.altLeft, "leftalt": .altLeft, "rightalt": Key(name: "AltRight")!][plain]
            guard let key = named ?? (KeyNames.byName[plain] ?? KeyNames.byName[part]).flatMap(Key.init(macCode:)),
                  !keys.contains(key), system == .mac || KeyCatalog.rows.contains(where: { $0.name == key.name && $0.win != nil }) else {
                return .failure(.init(token: part))
            }
            keys.append(key)
        }
        return .success(keys)
    }
    /// As written; `auto` when this computer has no such key (Fn on Windows): there the input method's own is pressed.
    package static func show(_ plan: Configuration.KeyPlan?, on system: KeyCatalog.System = .current) -> String {
        guard let keys = plan?.keys(on: system), !keys.isEmpty,
              system == .mac || keys.allSatisfy({ key in KeyCatalog.rows.contains { $0.name == key.name && $0.win != nil } }) else { return "auto" }
        return keys.map { key in
            (system == .win ? pc.first { $0.key == key.name }?.name : nil) ?? key.macCode.map(KeyNames.name) ?? key.name
        }.joined(separator: "+")
    }

    /// `set <name> <keys>|default`.
    static func set(_ s: CLISettings.Setting, _ text: String, draft: inout CLIDraft) throws {
        let id = s.path[1], shipped = Configuration.shipped.macros[id]!, before = draft.configuration, system = KeyCatalog.System.current
        var plan = shipped
        if !["default", "auto"].contains(text.lowercased()) {
            let keys: [Key]
            switch parse(text) {
            case .success(let found): keys = found
            case .failure(let unknown):
                throw CLIProblem("NO_KEY", subject: s.name, [L10n.t("cli.action.noKey.error", ["key": unknown.token]),
                                                             L10n.t("cli.set.takes.hint", ["name": s.name, "values": CLISettings.showRange(s)])])
            }
            // A held plan is one key (`Configuration.keyPlan`).
            guard shipped.mode == .tap || keys.count == 1 else {
                throw CLIProblem("BAD_VALUE", subject: s.name, [L10n.t("cli.set.voiceKey.oneKey.error", ["name": s.name])])
            }
            plan = .init(chord: keys, mode: shipped.mode, source: system)
            let current = before.macros[id] ?? shipped
            for other in KeyCatalog.System.allCases where other != system {
                plan.otherSystems[other] = current.source == other ? current.chord : current.otherSystems[other]
            }
        }
        var value = Configuration.object(plan)
        value["mode"] = plan.mode.rawValue
        // A file with the hold key alone is read as an older one that had a single key for both (`overlayLayers`).
        let toggle = before.macros["dictation_toggle"].map(Configuration.object)
        try draft.change { doc in
            doc.set(["macros", id], value)
            if id == "dictation", let toggle { doc.set(["macros", "dictation_toggle"], toggle) }
        }
    }

    /// One line for a change of either key, in the settings' names.
    package static let describer = CLIChanges.Describer(claims: { $0.count >= 2 && $0[0] == "macros" && ["dictation", "dictation_toggle"].contains($0[1]) }, lines: { changes, a, b in
        CLISettings.table.filter { $0.unit == .keys }.compactMap { s in
            let before = show(a.macros[s.path[1]]), after = show(b.macros[s.path[1]])
            guard before != after, changes.contains(where: { $0.path[1] == s.path[1] }) else { return nil }
            return CLIChanges.scope(nil) + "  " + s.name + ": " + before + " → " + after
        }
    })
}
