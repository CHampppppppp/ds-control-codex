import Foundation

/// PROFILE-VIEW §18 · AC-COVER B3: each function's voice-coil feel (`haptics.bindings`, an App's own in
/// `haptics.appBindings`) and each trigger's resting effect (`triggerEffects`), read as the App plays them and as the
/// page's `ui/src/core/feels.ts` writes them. The page and this file are held to the same answers by
/// `ui/src/core/feels.cases.json` (`FeelsParityTests`, `feels.test.ts`).
extension Configuration {
    /// The event a function with no feel of its own plays: the light default tap.
    package static let defaultFeelEvent = "binding-fired"

    /// Actions whose own feedback is the cue (desktop control on / off, dictation, the memo, handoff, the wheel, the
    /// Return guard, DS Control's own page keys): no default tap on top of it. The page's `hasOwnCue` is this list.
    package static func ownCue(_ action: Action) -> Bool {
        if action.system || action.interface { return true }
        switch action {
        case .none, .dictation, .dictation_toggle, .memo_record, .keyboard_toggle, .aida_toggle, .handoff, .computers: return true
        default: return false
        }
    }

    package enum FeelSound: Equatable {
        /// The default tap: the event, with its table row.
        case event(String)
        /// A cue chosen for this place, at the current feel and strength × gain.
        case cue(String, gain: Double)
    }

    /// The cue the default tap plays: the event table's, else the shipped one.
    package var defaultFeelCue: String {
        haptics.events[Self.defaultFeelEvent]?.cue ?? ConfigNames.shipped.events[Self.defaultFeelEvent] ?? "tick"
    }

    /// What `place` sounds when `action` fires there with `app`'s Profile in effect (nil: Global); nil: nothing.
    ///
    /// - The place has a feel (Global's, or the App's own): that one, even when the default is switched off in the
    ///   event table; one set to off is silent.
    /// - It has none: the default tap, unless the action already sounds a cue of its own.
    package func feelSound(_ place: String, action: Action?, app: String?) -> FeelSound? {
        if let own = bindingFeel(place, app: app) {
            guard own.enabled != false else { return nil }
            return .cue(own.cue ?? defaultFeelCue, gain: own.gain ?? 1)
        }
        // A combo's place with no action of its own (PS held: the app window) has its own feedback too.
        guard let action, !Self.ownCue(action) else { return nil }
        return .event(Self.defaultFeelEvent)
    }

    /// The feel chosen at `place` in Global (`app` nil) or in that App itself; nil: none chosen there.
    package func ownFeel(_ place: String, app: String?) -> HapticEventSetting? {
        guard let app else { return haptics.bindings[place] }
        return haptics.appBindings[app]?[place]
    }

    /// A place's path in the document: `base.cross` → `base`, `cross`; `triggers.hold:cross@1.0` → `triggers`, `hold:cross@1.0`.
    package static func placePath(_ place: String) -> [String] {
        place.split(separator: ".", maxSplits: 1).map(String.init)
    }

    /// The triggers a place pulls or holds (a key on L2 / R2, a combo with one in it): each has a resting effect.
    package static func placeSides(_ place: String) -> [String] {
        let parts = placePath(place)
        guard parts.count == 2 else { return [] }
        let inputs: [String]
        if parts[0] == "triggers" { inputs = Bindings.Trigger(parts[1]).map { $0.prefix + $0.inputs } ?? [] } else { inputs = [parts[1]] }
        return ["l2", "r2"].filter { side in inputs.contains { $0 == side || $0 == side + "Full" } }
    }

    /// The resting effect set for `side` in Global (`app` nil) or in that App itself; nil: none set there.
    package func ownResting(_ side: String, app: String?) -> String? {
        let resting = app.map { triggerEffects.apps[$0] ?? .init() } ?? triggerEffects.global
        return side == "l2" ? resting.l2 : resting.r2
    }
}

// MARK: - A feel goes with its function

extension Configuration {
    /// A feel that no longer belongs to the function it was chosen for (maintainer 2026-11-30: a place's function
    /// changed, its feel is cleared, on the page and in `dsctl` alike).
    package struct FeelCleared: Equatable {
        package enum Why: String {
            /// Another function is bound there now.
            case changed
            /// Nothing is bound there now.
            case removed
            /// The App's own key went back to Global's.
            case backToGlobal
            /// The App's Profile was deleted.
            case profileRemoved
        }
        package var app: String?
        package var place: String
        package var why: Why
    }

    /// What the function at `place` is for `app` (its own, else Global's): its action, and a private shortcut's keys
    /// (`binding:N` keeps its name when its keys are re-recorded).
    static func doing(_ c: Configuration, _ place: String, _ app: String?) -> String? {
        c.effective(for: app).action(atPlace: place).map { named($0, in: c) }
    }
    private static func named(_ action: Action, in c: Configuration) -> String {
        guard case .binding = action else { return action.rawValue }
        return action.rawValue + " " + CanonicalJSON.encode(ConfigDocument(c).value(at: ["macros", action.rawValue]))
    }
    /// What the combo at `place` was for `app` when it went to the trash; nil: it is not there.
    private static func trashed(_ c: Configuration, _ place: String, _ app: String?) -> String? {
        let path = placePath(place)
        guard !c.trash.isEmpty, path.count == 2 else { return nil }
        // The page's `pathKey`.
        let key = switch path[0] {
        case "macro": "seq:l1>" + path[1]
        case "base": "hold:" + (path[1].hasSuffix("Hold") ? String(path[1].dropLast(4)) : path[1])
        default: path[1]
        }
        guard let trigger = Bindings.Trigger(key)?.key, path[0] != "base" || path[1].hasSuffix("Hold"),
              let entry = c.trash.first(where: { Bindings.Trigger($0.key)?.key == trigger })?.value else { return nil }
        return named(app.flatMap { entry.apps[$0] } ?? entry.action, in: c)
    }

    /// The feels `after` keeps that went with their function, going from `before` to `after`:
    /// - a Profile deleted takes its feels with it (DS Control's own Profile is never deleted);
    /// - an App's own key back to Global's takes the App's own feel there;
    /// - a function changed or removed takes its own feel, Global's or an App's (an App that does what Global does
    ///   changes with Global);
    /// - a combo in the trash keeps its feels for when it comes back, until it is deleted there or another function
    ///   takes its place; a place with nothing bound before keeps its own.
    package static func feelsCleared(from before: Configuration, to after: Configuration) -> [FeelCleared] {
        guard !after.haptics.bindings.isEmpty || !after.haptics.appBindings.isEmpty else { return [] }
        lazy var was = ConfigDocument(before)
        lazy var now = ConfigDocument(after)
        let tables: [(app: String?, feels: [String: HapticEventSetting])] = [(nil, after.haptics.bindings)]
            + after.haptics.appBindings.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
        var out: [FeelCleared] = []
        for (app, feels) in tables {
            let gone = app.map { $0 != selfApp && before.apps[$0] != nil && after.apps[$0] == nil } ?? false
            for place in feels.keys.sorted() {
                if gone { out.append(.init(app: app, place: place, why: .profileRemoved)); continue }
                let path = placePath(place)
                let new = doing(after, place, app), bound = new != nil && new != Action.none.rawValue
                if !bound, trashed(after, place, app) != nil { continue }
                if let app, was.value(at: ["apps", app] + path) != nil, now.value(at: ["apps", app] + path) == nil {
                    out.append(.init(app: app, place: place, why: .backToGlobal)); continue
                }
                let live = doing(before, place, app)
                guard let old = live == nil || live == Action.none.rawValue ? trashed(before, place, app) : live, old != Action.none.rawValue, new != old else { continue }
                out.append(.init(app: app, place: place, why: bound ? .changed : .removed))
            }
        }
        return out
    }

    /// A trigger's resting effect that went with the last function on that trigger.
    package struct RestCleared: Equatable {
        package var app: String?
        package var side: String
    }

    /// The resting effects `after` keeps that went with their functions, going from `before` to `after`. A trigger has
    /// one effect for every function on it, so it stays while any is left (another function included) and goes with the
    /// last one, a combo moved to the trash included:
    /// - a Profile deleted takes both of its sides;
    /// - an App's own side goes with the last function the App itself has on that trigger;
    /// - Global's goes when neither Global nor any App has one there.
    /// A side with no function before keeps its effect: it was chosen for the App, not for a function (the trigger page).
    package static func restsCleared(from before: Configuration, to after: Configuration) -> [RestCleared] {
        let effects = after.triggerEffects
        guard effects.global != .init() || !effects.apps.isEmpty else { return [] }
        // Only what a layer sets itself: an App's differences from Global, Global's from the factory table (L1 + R2 types
        // @ there), so a key that ships with the App does not hold on to an effect chosen for one the user removed.
        let was = ConfigDocument(root: before.object(differencesOnly: true)), now = ConfigDocument(root: after.object(differencesOnly: true))
        func used(_ side: String, _ app: String?, in doc: ConfigDocument) -> Bool {
            let apps = doc.value(at: ["apps"]) as? [String: Any] ?? [:]
            // DS Control's own page keys are shipped, not functions Global's effect was chosen for.
            let layers = app.map { [apps[$0]] } ?? [doc.root] + apps.filter { $0.key != selfApp }.map(\.value)
            return layers.contains { layer in
                ["base", "macro", "triggers"].contains { section in
                    ((layer as? [String: Any])?[section] as? [String: Any] ?? [:]).contains { slot, action in
                        action as? String != Action.none.rawValue && placeSides(section + "." + slot).contains(side)
                    }
                }
            }
        }
        var out: [RestCleared] = []
        for app in [nil] + effects.apps.keys.sorted().map(Optional.some) {
            let gone = app.map { $0 != selfApp && before.apps[$0] != nil && after.apps[$0] == nil } ?? false
            for side in ["l2", "r2"] where after.ownResting(side, app: app) != nil {
                if gone || used(side, app, in: was) && !used(side, app, in: now) { out.append(.init(app: app, side: side)) }
            }
        }
        return out
    }

    /// `next` without what belonged to a function, a trigger or a Profile that `before` had and it has not
    /// (`Belongings`), and which feels and resting effects those were. The one place anything is let go.
    package static func following(from before: Configuration, to next: Configuration) throws -> (next: Configuration, feels: [FeelCleared], rests: [RestCleared]) {
        let feels = feelsCleared(from: before, to: next), rests = restsCleared(from: before, to: next)
        var document = ConfigDocument(next)
        var paths = feels.map { CLIFeels.path($0.place, app: $0.app) } + rests.map { CLIFeels.restPath($0.side, app: $0.app) }
        for app in before.apps.keys where app != selfApp && next.apps[app] == nil {
            paths += Belongings.ofProfile.map { $0.path + [app] }.filter { document.value(at: $0) != nil }
        }
        for path in paths { document.set(path, nil) }
        // A table left empty is not written.
        for table in paths.map({ Array($0.dropLast()) }) where table != ["haptics", "bindings"] && (document.value(at: table) as? [String: Any])?.isEmpty == true {
            document.set(table, nil)
        }
        // An unnamed shortcut goes with its last use; the page keeps one a combo in the trash names.
        let was = unnamedUsed(before), now = unnamedUsed(next)
        let unused = next.macros.keys.filter { was.contains($0) && !now.contains($0) }
        for id in unused { document.set(["macros", id], nil) }
        guard !paths.isEmpty || !unused.isEmpty else { return (next, [], []) }
        var out = try validated(document.data)
        out.trash = next.trash; out.editedAt = next.editedAt   // a document leaves the local keys out
        return (out, feels, rests)
    }
    /// The `binding:N` shortcuts something names, the trash included.
    private static func unnamedUsed(_ c: Configuration) -> Set<String> {
        guard c.macros.keys.contains(where: { $0.hasPrefix("binding:") }) else { return [] }
        var out = Set(c.trash.values.flatMap { [$0.action] + $0.apps.values }.map(\.rawValue))
        func walk(_ value: Any) {
            if let text = value as? String, text.hasPrefix("binding:") { out.insert(text) }
            if let object = value as? [String: Any] { object.values.forEach(walk) }
            if let list = value as? [Any] { list.forEach(walk) }
        }
        walk(ConfigDocument(c).root.filter { $0.key != "macros" })
        return out
    }
}
