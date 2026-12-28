import Foundation

/// R1, the only conflict rule in the program: one input pattern has at most one effect.
/// Many patterns may share an effect, so effects are never compared.
/// Every section of a configuration, and every built-in gesture, is lowered to `Trigger` first,
/// so the same pattern written in two places is found too.
package enum Bindings {
    package enum Gesture: String { case tap, hold, double, chord, seq }

    package struct Trigger: Hashable {
        package let gesture: Gesture
        package let inputs: [String]  // chord and hold: canonical order; seq: the steps as entered; otherwise exactly one
        /// seq only: the keys held first (1–2), in the order they go down.
        package let prefix: [String]
        /// CFG-INPUT (design 4.1): hold only — how long the inputs are held together, in tenths of a second (3–30).
        /// nil is the old long-press of one key (`ComboTiming.holdTime`).
        package let tenths: Int?
        package var seconds: Double? { tenths.map { Double($0) / 10 } }
        package init(_ gesture: Gesture, _ inputs: [String], after prefix: [String] = [], seconds: Double? = nil) {
            self.gesture = gesture
            // In a hold a stick direction is always the push to the edge (`lsDown`); `leftStickDown` there is read as it.
            let inputs = gesture == .hold ? inputs.map { Bindings.edgeOf[$0] ?? $0 } : inputs
            self.inputs = gesture == .chord || gesture == .hold ? inputs.sorted { order($0) < order($1) } : inputs
            self.prefix = gesture == .seq ? prefix : []
            self.tenths = gesture == .hold ? seconds.map { Int(($0 * 10).rounded()) } : nil
        }
        /// `gesture:input`, chord members joined by `+`; `seq:l1+l2>up,up` holds the prefix, then presses the steps;
        /// `hold:lsDown+rsDown@1.0` holds a group together for that many seconds (0.3–3, tenths).
        package init?(_ text: String) {
            let parts = text.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 2, let gesture = Gesture(rawValue: parts[0]) else { return nil }
            var body = parts[1], prefix: [String] = [], seconds: Double?
            if gesture == .seq {
                let halves = body.split(separator: ">", omittingEmptySubsequences: false).map(String.init)
                guard halves.count == 2 else { return nil }
                prefix = halves[0].split(separator: "+", omittingEmptySubsequences: false).map(String.init); body = halves[1]
                guard (1...2).contains(prefix.count), Set(prefix).count == prefix.count, prefix.allSatisfy(buttons.contains) else { return nil }
            }
            if gesture == .hold, let at = body.firstIndex(of: "@") {
                let number = String(body[body.index(after: at)...])
                guard number.range(of: #"^[0-9](\.[0-9])?$"#, options: .regularExpression) != nil, let value = Double(number),
                      Self.holdSeconds.contains(value) else { return nil }
                seconds = value; body = String(body[..<at])
            }
            let items = body.split(separator: gesture == .seq ? "," : "+", omittingEmptySubsequences: false).map(String.init)
            switch gesture {
            case .chord: guard (2...4).contains(items.count), Set(items).count == items.count, items.allSatisfy({ buttons.contains($0) || fulls.contains($0) }) else { return nil }
            case .seq: guard (1...16).contains(items.count), items.allSatisfy({ (buttons.contains($0) || sticks.contains($0) || fulls.contains($0)) && !prefix.contains($0) }) else { return nil }
            case .hold:
                let items = items.map { edgeOf[$0] ?? $0 }
                guard (1...4).contains(items.count), Set(items).count == items.count else { return nil }
                if items.count == 1, seconds == nil { guard buttons.contains(items[0]) || touch[items[0]] != nil else { return nil } }
                else { guard items.allSatisfy(Self.holdInputs.contains) else { return nil } }
            default: guard items.count == 1, buttons.contains(items[0]) || touch[items[0]] != nil else { return nil }
            }
            self.init(gesture, items, after: prefix, seconds: seconds)
        }
        package static let holdSeconds = 0.3...3.0
        /// What a hold of a group may hold: keys, R3, a stick pushed to the edge, a trigger pulled to the end, touchpad regions.
        package static let holdInputs = Set(buttons + ["r3"] + edges + fulls + touch.keys).subtracting(["l2", "r2"])
        /// A hold of several inputs, or of one that is not a key (a stick, a trigger to the end, R3): watched by
        /// `GestureStage`. A key held alone, with or without a time, stays `TriggerStage`'s long-press.
        package var group: Bool { gesture == .hold && (inputs.count > 1 || !buttons.contains(inputs[0]) && touch[inputs[0]] == nil) }
        package var key: String {
            switch gesture {
            case .seq: return "seq:" + prefix.joined(separator: "+") + ">" + inputs.joined(separator: ",")
            case .hold: return "hold:" + inputs.joined(separator: "+") + (seconds.map { "@" + String(format: "%.1f", $0) } ?? "")
            default: return gesture.rawValue + ":" + inputs.joined(separator: "+")
            }
        }
        package var label: String {
            let names = inputs.map { Bindings.labels[$0] ?? $0 }
            switch gesture {
            case .tap: return names[0]
            case .hold: return tenths == nil && names.count == 1 ? L10n.t("app.bindings.trigger.hold.name", ["input": names[0]])
                : L10n.t("app.bindings.trigger.holdFor.name", ["inputs": names.joined(separator: "+"), "seconds": String(format: "%.1f", seconds ?? ComboTiming.holdTime)])
            case .double: return L10n.t("app.bindings.trigger.double.name", ["input": names[0]])
            case .chord: return names.joined(separator: "+")
            case .seq: return L10n.t("app.bindings.trigger.seq.name", ["prefix": prefix.map { Bindings.labels[$0] ?? $0 }.joined(separator: "+"), "inputs": names.joined(separator: " ")])
            }
        }
    }

    package struct Binding: Equatable {
        package let trigger: Trigger, effect: String, path: String
        package var origin: String { path }
    }

    package struct Conflict: Error, Equatable, CustomStringConvertible {
        package let a: Binding, b: Binding, scope: String?
        /// In words only: a card's own path adds nothing to its label; built-ins and prefixes say where they come from.
        package var description: String {
            func side(_ x: Binding) -> String {
                ["base.", "macro.", "triggers."].contains { x.path.hasPrefix($0) } ? L10n.t("app.bindings.conflict.side.name", ["label": x.trigger.label])
                    : L10n.t("app.bindings.conflict.sideFrom.name", ["label": x.trigger.label, "path": x.path.hasPrefix("input.gestures.") ? L10n.t("app.bindings.systemGesture.name") : x.path])
            }
            let conflict = side(a) == side(b) ? L10n.t("app.bindings.conflict.duplicate.error", ["side": side(a)]) : L10n.t("app.bindings.conflict.same.error", ["a": side(a), "b": side(b)])
            return scope.map { L10n.t("app.bindings.conflict.scoped.error", ["scope": $0, "conflict": conflict]) } ?? conflict
        }
    }

    /// Every conflict found, so the page can mark all of them at once.
    package struct Rejection: Error, CustomStringConvertible {
        package let conflicts: [Conflict]
        package var description: String { conflicts.map(\.description).joined(separator: L10n.t("app.list.clauseSeparator.name")) }
    }

    package static func overlaps(_ a: Trigger, _ b: Trigger) -> Bool {
        guard a.gesture == b.gesture else { return false }  // tap / hold / double / chord are told apart by timing
        switch a.gesture {
        // CFG-INPUT (design 4.1): one hold's inputs holding all of another's is the same input, whatever the times.
        case .hold: let x = Set(a.inputs), y = Set(b.inputs); return x.isSubset(of: y) || y.isSubset(of: x)
        case .seq: return a.prefix == b.prefix && a.inputs == b.inputs  // a shorter run is fine: it waits for the release
        case .chord: let x = Set(a.inputs), y = Set(b.inputs); return x.isSubset(of: y) || y.isSubset(of: x)
        // Design 13: a smaller touchpad region overrides a larger one (the runtime picks the smallest bound), so only the same input clashes.
        default: return a.inputs[0] == b.inputs[0]
        }
    }

    package static func conflicts(_ bindings: [Binding], scope: String? = nil) -> [Conflict] {
        let list = bindings.sorted { $0.path < $1.path }
        return list.indices.flatMap { i in
            list[(i+1)...].filter { overlaps(list[i].trigger, $0.trigger) }.map { Conflict(a: list[i], b: $0, scope: scope) }
        }
    }

    /// Built-in gestures nothing else may claim. CFG-INPUT: the desktop switch, the stick lock, the Return guard, PS,
    /// the web layer and the wheel are system actions now, bound in `input.gestures` (each found there, under its path).
    /// The L1 layer and the R1 switcher stay fixed: they change what other keys mean while held (design 4.1).
    @PerLanguage package static var reserved: [Binding] = [
        .init(trigger: .init(.hold, ["r1"]), effect: "r1Switcher", path: L10n.t("app.bindings.builtIn.switcher.name")),
        .init(trigger: .init(.hold, ["l1"]), effect: "l1Layer", path: L10n.t("app.bindings.builtIn.layer.name")),
    ]

    package static let buttons = ["l1", "r1", "l2", "r2", "l3", "r3", "cross", "circle", "square", "triangle",
                          "create", "options", "home", "up", "down", "left", "right"]
    package static let sticks = ["Up", "Down", "Left", "Right"].flatMap { ["leftStick" + $0, "rightStick" + $0] }
    /// CFG-INPUT (maintainer 2026-11-25): a stick pushed to the edge (`parameters.stickEdge`, 0.85 by default), as
    /// `l2Full` is a trigger pulled to the end. Only a hold of a group uses them; a group may be sticks alone.
    package static let edges = ["Up", "Down", "Left", "Right"].flatMap { ["ls" + $0, "rs" + $0] }
    /// `leftStickDown` → `lsDown`: the same direction, pushed to the edge.
    package static let edgeOf = Dictionary(uniqueKeysWithValues: ["Up", "Down", "Left", "Right"].flatMap { [("leftStick" + $0, "ls" + $0), ("rightStick" + $0, "rs" + $0)] })
    /// CFG-INPUT: a trigger pulled to the end (`parameters.safeThreshold`, 0.92 by default).
    package static let fulls = ["l2Full", "r2Full"]
    /// Touchpad regions as sets of quadrants (q1 top right, counterclockwise).
    package static let touch: [String: Set<Int>] = ["touchpad": [1, 2, 3, 4], "touchpadLeft": [2, 3], "touchpadRight": [1, 4],
                                            "touchpadQ1": [1], "touchpadQ2": [2], "touchpadQ3": [3], "touchpadQ4": [4]]
    /// The canonical order of a chord's or a hold's inputs (the page's stand-in describer has a copy, pinned by
    /// `KeyFactsFixtureTests`).
    package static let ordering = buttons + ["r3"] + sticks + edges + fulls + touch.keys.sorted()
    private static func order(_ input: String) -> Int { ordering.firstIndex(of: input) ?? ordering.count }
    /// The buttons' characters come from the one key table (`PadKeys.symbols`, KEY-ICONS); the rest are words.
    @PerLanguage package static var labels: [String: String] = PadKeys.symbols.merging([
        "leftStickUp": L10n.t("app.bindings.leftStickUp.name"), "leftStickDown": L10n.t("app.bindings.leftStickDown.name"), "leftStickLeft": L10n.t("app.bindings.leftStickLeft.name"), "leftStickRight": L10n.t("app.bindings.leftStickRight.name"),
        "rightStickUp": L10n.t("app.bindings.rightStickUp.name"), "rightStickDown": L10n.t("app.bindings.rightStickDown.name"), "rightStickLeft": L10n.t("app.bindings.rightStickLeft.name"), "rightStickRight": L10n.t("app.bindings.rightStickRight.name"),
        "touchpad": L10n.t("app.bindings.touchpad.name"), "touchpadLeft": L10n.t("app.bindings.touchpadLeft.name"), "touchpadRight": L10n.t("app.bindings.touchpadRight.name"),
        "touchpadQ1": L10n.t("app.bindings.touchpadQ1.name"), "touchpadQ2": L10n.t("app.bindings.touchpadQ2.name"), "touchpadQ3": L10n.t("app.bindings.touchpadQ3.name"), "touchpadQ4": L10n.t("app.bindings.touchpadQ4.name"),
        "lsUp": L10n.t("app.bindings.lsUp.name"), "lsDown": L10n.t("app.bindings.lsDown.name"), "lsLeft": L10n.t("app.bindings.lsLeft.name"), "lsRight": L10n.t("app.bindings.lsRight.name"),
        "rsUp": L10n.t("app.bindings.rsUp.name"), "rsDown": L10n.t("app.bindings.rsDown.name"), "rsLeft": L10n.t("app.bindings.rsLeft.name"), "rsRight": L10n.t("app.bindings.rsRight.name"),
        "l2Full": L10n.t("app.bindings.l2Full.name"), "r2Full": L10n.t("app.bindings.r2Full.name")]) { $1 }
}

extension Configuration {
    /// Every input pattern this configuration claims, from every section, plus the built-in ones.
    package var bindings: [Bindings.Binding] {
        var list = Bindings.reserved
        for (slot, action) in base where action != .none && slot != "leftStick" && slot != "rightStick" {
            let trigger: Bindings.Trigger = slot == "optionsHold" ? .init(.hold, ["options"])
                : slot == "touchpadHold" ? .init(.hold, ["touchpad"]) : .init(.tap, [slot])
            list.append(.init(trigger: trigger, effect: action.rawValue, path: "base." + slot))
        }
        for (slot, action) in macro where action != .none {
            list.append(.init(trigger: .init(.seq, [slot], after: ["l1"]), effect: action.rawValue, path: "macro." + slot))
        }
        for (trigger, action) in triggers where action != .none {
            list.append(.init(trigger: trigger, effect: action.rawValue, path: "triggers." + trigger.key))
        }
        // Holding a prefix waits for what follows, so it gives up that key's long-press and double-press
        // (two keys: pressing them together). L1 is the built-in layer, already reserved.
        // CFG-INPUT: the system gestures (Global only; an app's effective configuration carries the same ones).
        // The Return guard's own L1 + ↓ never claimed `macro.down` (the engine skips that key while L1 is held), so a
        // file that set it stays valid; another key chosen for it does claim that key's L1 combination.
        for (trigger, action) in input.gestures where !(action == .system_returnArm && trigger == Configuration.Input.returnArmDefault) {
            list.append(.init(trigger: trigger, effect: action.rawValue, path: "input.gestures." + trigger.key))
        }
        let prefixes = Set(triggers.filter { $0.value != .none && $0.key.gesture == .seq }.map(\.key.prefix)).subtracting([["l1"]])
        for prefix in prefixes.sorted(by: { $0.joined() < $1.joined() }) {
            let claims: [Bindings.Trigger] = prefix.count == 1 ? [.init(.hold, prefix), .init(.double, prefix)] : [.init(.chord, prefix)]
            let name = L10n.t("app.bindings.prefix.name", ["inputs": prefix.map { Bindings.labels[$0] ?? $0 }.joined(separator: "+")])
            list += claims.map { .init(trigger: $0, effect: "prefix", path: name) }
        }
        return list
    }
}
