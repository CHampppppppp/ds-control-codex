import Foundation

/// FEEL-OWNER: who each part of the configuration belongs to, so that what served a function, a trigger or a Profile
/// goes when that does. Every write that can remove one ends in `Configuration.following(from:to:)`, which reads this
/// list; the page's is `ui/src/core/belongings.ts`, and both are held to `belongings` in `ui/src/core/feels.cases.json`.
///
/// A new setting that a function or an App can have (a light, a sound, a spoken line) gets a row here and is then
/// cleaned, copied, moved and exported with its owner. `BelongingsTests` fails on a table that says nothing.
package enum Belongings {
    package enum Owner: String {
        /// An App's Profile: goes when the Profile is deleted. Every per-App table below but a `shared` one does.
        case profile
        /// The function at one place (`base.cross`): goes when that function is changed or removed.
        case place
        /// All functions on one trigger: goes with the last of them.
        case trigger
        /// Whatever names it: goes with the last use (an unnamed shortcut, `binding:N`).
        case uses
        /// Nobody: a library entry, a table by state or event, or a choice about the App made apart from its Profile.
        case shared
    }
    package struct Row {
        package let path: [String]
        package let owner: Owner
        /// Keyed by App (`light.apps.<app>`).
        package var perApp: Bool { SchemaV2.appKeyed.contains(path) }
    }
    static func row(_ path: String, _ owner: Owner) -> Row { Row(path: path.split(separator: ".").map(String.init), owner: owner) }

    package static let rows: [Row] = [
        row("apps", .profile),
        row("haptics.bindings", .place), row("haptics.appBindings", .place),
        row("triggerEffects.global", .trigger), row("triggerEffects.apps", .trigger),
        row("light.apps", .profile),
        row("macros", .uses),
        // Libraries, used by name from anywhere.
        row("haptics.cues", .shared), row("haptics.materials", .shared), row("triggerEffects.library", .shared),
        // By event, state or use, whichever function causes it.
        row("haptics.events", .shared), row("triggerUses", .shared),
        row("light.states", .shared), row("light.priority", .shared), row("light.agent", .shared),
        // A reminder holds its own light, sound and voice, so they go with it.
        row("reminders.items", .shared),
        // About the App itself, set with or without a Profile: a game gets the controller, what an Agent may do there.
        row("handBack", .shared), row("agent.apps", .shared),
    ]
    /// The per-App tables that go with, and move with, a Profile (its layer in `apps` aside).
    package static let ofProfile = rows.filter { $0.perApp && $0.owner != .shared && $0.path != ["apps"] }
}
