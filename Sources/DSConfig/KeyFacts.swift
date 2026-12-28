import Foundation

/// AC-COVER B2 (supplement §四 3): the one describer of an app's keys. `dsctl` (`keys`, `key`, what is the app's
/// own) and the page's Profile manual (`describeKeys`: the page sends its draft and arranges the facts it gets back)
/// both read these, so the two never disagree about what an app sets.
///
/// An app's own key is a place where its configuration differs from where its Profile starts (`appStart`: Global, and
/// for DS Control Global with its interface keys): exactly what the saved file keeps for it.
package struct KeyFact: Equatable {
    /// `press` is a plain press; `l1` is holding L1 first (the L1 layer); `touch` a touchpad region.
    package enum Pattern: String { case press, double, hold, l1, chord, seq, touch }
    /// Whose value it is: the app's own, Global's, or DS Control's shipped interface key.
    package enum Source: String { case own, global, selfDefault }

    package let place: CLIPlace
    /// Where it is stored in the layer: `base.l2`, `macro.cross`, `triggers.double:triangle` (a combo as the draft
    /// spells it, when the facts were made from one).
    package let path: String
    /// The key it hangs on (`l2`, `triangle`, `touchpad`, `leftStickUp`): the last key of a chord or a sequence.
    package let key: String
    package let pattern: Pattern
    /// The combo's key, when the place is more than one key's pattern (a chord, a sequence, a timed hold, a region).
    package let combo: String?
    /// The action there (`none` where the app turns off what Global does).
    package let action: String
    /// What Global (for DS Control's base keys: its shipped key) does there, when this replaces something.
    package let was: String?
    package let source: Source
    package var inherited: Bool { source != .own }

    package var json: [String: Any] {
        var o: [String: Any] = ["path": path, "key": key, "pattern": pattern.rawValue, "action": action, "source": source.rawValue]
        if let combo { o["combo"] = combo }
        if let was { o["was"] = was }
        if inherited { o["inherited"] = true }
        return o
    }
}

/// One app's keys: its own (`entries`), and every plain press it takes from Global or the shipped keys (`inherited`).
package struct LayerFacts: Equatable {
    package let app: String
    package let entries: [KeyFact]
    package let inherited: [KeyFact]
    /// The app's own fact at a place, nil when the place is not the app's own.
    package func own(_ place: CLIPlace) -> KeyFact? { entries.first { $0.place == place } }
    package var json: [String: Any] { ["entries": entries.map(\.json), "inherited": inherited.map(\.json)] }
}

package enum KeyFacts {
    /// Every app's keys, by bundle id. `raw`: the draft the configuration was read from, so a combo keeps the
    /// spelling the draft gives it (the page edits it by that path).
    package static func all(_ c: Configuration, raw: [String: Any]? = nil) -> [String: LayerFacts] {
        let apps = raw?["apps"] as? [String: Any] ?? [:]
        return Dictionary(uniqueKeysWithValues: c.apps.keys.map { id in
            (id, layer(c, app: id, spelled: spelling((apps[id] as? [String: Any])?["triggers"] as? [String: Any])))
        })
    }
    package static func json(_ c: Configuration, raw: [String: Any]? = nil) -> [String: Any] { all(c, raw: raw).mapValues(\.json) }

    /// How the draft spells each combo in `triggers`, by the combo's key.
    private static func spelling(_ triggers: [String: Any]?) -> [String: String] {
        var spelled: [String: String] = [:]
        for key in (triggers ?? [:]).keys { if let t = Bindings.Trigger(key) { spelled[t.key] = key } }
        return spelled
    }

    /// PF-01 (design.md §3.15.4): Global's own keys, the places where it differs from Global as shipped. The page's
    /// 方案 board draws these for 全局. Nothing is inherited: Global is where every app starts.
    package static func global(_ c: Configuration, raw: [String: Any]? = nil) -> LayerFacts {
        LayerFacts(app: "", entries: changes(c, from: .shippedGlobal, spelled: spelling(raw?["triggers"] as? [String: Any])), inherited: [])
    }

    /// Every place where `own` differs from `start`, with what `start` had there.
    private static func changes(_ own: Configuration, from start: Configuration, spelled: [String: String]) -> [KeyFact] {
        var entries: [KeyFact] = []
        func add(_ place: CLIPlace, _ text: String, _ value: Configuration.Action?, _ before: Configuration.Action?) {
            guard value != before else { return }
            let action = value ?? Configuration.Action.none
            let was = before.flatMap { $0 == .none || $0 == action ? nil : $0.rawValue }
            let shape = shape(place, combo: text)
            entries.append(KeyFact(place: place, path: text, key: shape.key, pattern: shape.pattern, combo: shape.combo,
                                   action: action.rawValue, was: was, source: .own))
        }
        for slot in Set(own.base.keys).union(start.base.keys).sorted() { add(.base(slot), "base." + slot, own.base[slot], start.base[slot]) }
        for slot in Set(own.macro.keys).union(start.macro.keys).sorted() { add(.macro(slot), "macro." + slot, own.macro[slot], start.macro[slot]) }
        for t in Set(own.triggers.keys).union(start.triggers.keys).sorted(by: { $0.key < $1.key }) {
            add(.trigger(t), "triggers." + (spelled[t.key] ?? t.key), own.triggers[t], start.triggers[t])
        }
        return entries
    }

    /// One app's keys; an app with no Profile has none of its own.
    package static func layer(_ c: Configuration, app id: String, spelled: [String: String] = [:]) -> LayerFacts {
        guard let own = c.apps[id] else { return LayerFacts(app: id, entries: [], inherited: []) }
        let entries = changes(own, from: c.appStart(id), spelled: spelled)
        let source: KeyFact.Source = id == Configuration.selfApp ? .selfDefault : .global
        let inherited: [KeyFact] = baseSlots(id).compactMap { slot in
            guard !entries.contains(where: { $0.place == .base(slot) }), let action = own.base[slot] else { return nil }
            let shape = shape(.base(slot), combo: "base." + slot)
            return KeyFact(place: .base(slot), path: "base." + slot, key: shape.key, pattern: shape.pattern, combo: nil, action: action.rawValue,
                           was: nil, source: source)
        }
        return LayerFacts(app: id, entries: entries, inherited: inherited)
    }

    /// The base slots an app's layer has (the page's catalog lists the same): DS Control's adds the two sticks.
    package static func baseSlots(_ app: String?) -> [String] {
        Configuration.baseSlotIDs + (app == Configuration.selfApp ? ["leftStick", "rightStick"] : [])
    }

    /// The key a place hangs on and how it is pressed. `combo`: the combo's key as it is spelled.
    package static func shape(_ place: CLIPlace, combo text: String) -> (key: String, pattern: KeyFact.Pattern, combo: String?) {
        switch place {
        case .macro(let slot): return (slot, .l1, nil)
        case .base(let slot): return slot.hasSuffix("Hold") ? (String(slot.dropLast(4)), .hold, nil) : (slot, .press, nil)
        case .trigger(let t), .gesture(let t):
            let combo = text.hasPrefix("triggers.") ? String(text.dropFirst("triggers.".count)) : t.key
            let pattern: KeyFact.Pattern
            switch t.gesture {
            case .tap: return ("touchpad", .touch, combo)
            case .double: pattern = .double
            case .hold: pattern = .hold
            case .chord: pattern = .chord
            case .seq: pattern = .seq
            }
            if (t.gesture == .double || t.gesture == .hold), t.inputs.count == 1, t.seconds == nil, keyOf(t.inputs[0]) == t.inputs[0] {
                return (t.inputs[0], pattern, nil)
            }
            return (keyOf(t.inputs.last ?? ""), pattern, combo)
        }
    }
    /// The key an input is on: a touchpad region on the touchpad, `l2Full` on L2, `lsDown` (pushed to the edge) on the
    /// left stick's down.
    static func keyOf(_ input: String) -> String {
        if input.hasPrefix("touchpad") { return "touchpad" }
        if input == "l2Full" || input == "r2Full" { return String(input.prefix(2)) }
        for (short, stick) in [("ls", "leftStick"), ("rs", "rightStick")] {
            for way in ["Up", "Down", "Left", "Right"] where input == short + way { return stick + way }
        }
        return input
    }
}
