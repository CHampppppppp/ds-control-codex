import Foundation

/// Registry for the `pick` business module (agent-work-interface v2.5, `registry/objects/`).
///
/// The one place the words of `dsctl pick` are listed: subcommands, actions, element kinds, positions, states, scroll
/// directions, limits, and which refusal code leads to which "next step" hint. Parsing, help, the wire timeout and the
/// reply all read these lists; nothing else spells them out.
package enum PickRegistry {
    // MARK: Words

    /// `dsctl pick <subcommand>`; any other first word is a search word or an element id.
    package static let subcommands: [String] = ["list", "show", "read", "target", "fill", "insert", "scroll", "keys", "type", "clipboard", "run", "cancel"]
    /// The subcommand whose argument is a script file `dsctl` reads itself (`pick run <file|->`).
    package static let scriptSubcommand = "run"
    /// Subcommands that act on the screen and may wait for the person on the controller.
    package static let actingSubcommands: Set<String> = ["fill", "insert", "scroll", "keys", "type", "clipboard"]

    package static let actions: [String] = ["press", "menu", "focus", "new-tab", "increment", "decrement", "fill", "insert"]
    /// The action used when a step names none.
    package static let defaultAction = "press"
    /// Actions that take the text to enter as their remaining words.
    package static let textActions: Set<String> = ["fill", "insert"]
    package static let kinds: [String] = ["link", "button", "input", "select", "toggle", "other"]
    package static let scrollDirections: [String] = ["down", "up", "left", "right"]
    package static let positions: [String] = ["top-left", "top", "top-right", "left", "center", "right", "bottom-left", "bottom", "bottom-right"]
    package static let states: [String] = ["checked", "unchecked", "selected", "focused"]
    /// `pick scroll … --in <id>` (and the same in a `pick run` scroll line): the scroll area, or the element whose
    /// nearest scrolling box, to scroll instead of the page.
    package static let scrollAreaOption = "--in"

    // MARK: Keys and the clipboard

    /// `pick clipboard <word>`: the word that writes; without it the clipboard is read.
    package static let clipboardSetWord = "set"
    /// How many key combinations one `pick keys` call sends.
    package static let maxKeyCombos = 8
    /// The longest text `pick clipboard set` takes, and the most `pick clipboard` gives back.
    package static let maxClipboardChars = 20000
    /// A clipboard line longer than this is shortened in the reply (`--json` has the whole text).
    package static let maxClipboardLineChars = 600
    /// The modifier keys of a combination (either side).
    package static let modifierKeys: Set<Int> = [54, 55, 56, 58, 59, 60, 61, 62]
    /// Shortcuts macOS itself answers, whatever app is in front: they would take the keyboard away from the target
    /// (Spotlight, the app switcher, Mission Control, lock, force quit, log out), so the tier of the target app would no
    /// longer say where the next keys go. Refused as `SYSTEM_SHORTCUT`. Each is its modifiers and its key, as key codes.
    package static let systemShortcuts: [(modifiers: Set<Int>, key: Int)] = [
        ([55], 49), ([55, 58], 49), ([59], 49),          // Spotlight, Finder search, input source
        ([55], 48), ([55, 56], 48), ([55], 50),          // app switcher, window switcher
        ([59], 126), ([59], 125), ([59], 123), ([59], 124), // Mission Control and Spaces
        ([55, 59], 12), ([55, 58], 53), ([55, 56], 12), ([55, 56, 58], 12), // lock, force quit, log out
        ([55, 59], 49),                                   // emoji and symbols panel
    ]
    /// Key combinations that change nothing in the target: select all, copy, and moving the view. Keys made only of
    /// these are sent without asking, whatever the tier (like every read and like scrolling). Copy does replace the
    /// clipboard, which is how the text of a canvas is read. Arrows, space, return, escape and tab are not here: in a
    /// list, a menu or a terminal they choose, press or run something.
    package static let readOnlyShortcuts: [(modifiers: Set<Int>, key: Int)] = [
        ([55], 0), ([55], 8),                             // select all, copy
        ([], 116), ([], 121), ([], 115), ([], 119),       // page up, page down, home, end
    ]
    /// The `fn` / Globe key: its combinations are the system's (dictation, emoji, window tiling).
    package static let functionKey = 63

    // MARK: Limits

    package static let pageSize = 20
    package static let readPageSize = 40
    package static let maxWhyChars = 1000
    package static let maxInputChars = 2000
    package static let maxScrollPages = 5
    /// How many scroll areas a reply lists (the page sends at most this many, largest first).
    package static let maxScrollAreas = 6
    package static let maxScriptSteps = 12
    package static let maxIdsPerAction = 3
    package static let waitTimeoutRange: ClosedRange<Double> = 0.5...10.0
    package static let defaultWaitTimeout = 3.0
    /// How many added, removed and changed elements a post-action delta lists (the rest are counted).
    package static let maxDeltaAdded = 12
    package static let maxDeltaRemoved = 8
    package static let maxDeltaChanged = 8
    /// A web page or window title longer than this is shortened in the middle.
    package static let maxTitleColumns = 60
    /// `pick show` prints at most this many characters of a value; secure fields are always masked.
    package static let maxFullValueChars = 8000

    // MARK: The person and the Agent (collaboration)

    /// An Agent action about to be performed waits while the person uses the mouse, keyboard or controller, and goes
    /// once the person has been still this long (seconds).
    package static let personQuietSeconds = 1.5
    /// The person kept working this long while an action waited: it is handed back (`PERSON_BUSY`), nothing done.
    /// Below the `dsctl` wait for acting calls (`ToolWire.pickClientTimeout`).
    package static let personBusySeconds = 30.0
    /// How many of the person's actions a reply lists (the rest are counted).
    package static let maxPersonActions = 8
    /// Refusals after which the reply says what the person changed.
    package static let personDiffCodes: Set<String> = ["CHANGED_BY_PERSON", "PERSON_BUSY"]
    /// GO-3: the screen is locked; every call is refused while it lasts.
    package static let screenLockedCode = "SCREEN_LOCKED"

    // MARK: Refusals

    /// Refusal code → the locale key of its "next step" hint, for codes whose hint takes no values.
    /// Codes whose hint depends on the request (`MENU_NOT_OPENED`, `ACTIVATE_FAILED`, `NOT_FOUND`, `BAD_ACTION`, `USAGE`)
    /// are written by the describer.
    package static let refusalHints: [String: String] = [
        "STALE_ELEMENT": "cli.pick.stale.hint",
        "DECLINED": "cli.pick.declined.hint",
        "TAKEOVER": "cli.pick.takeover.hint",
        "TIMEOUT": "cli.pick.timeout.hint",
        "BUSY": "cli.pick.busy.hint",
        "NO_FOCUSED_INPUT": "cli.pick.noFocusedInput.hint",
        "NEEDS_WHY": "cli.pick.needsWhy.hint",
        "TIER_POLICY": "cli.pick.tierPolicy.hint",
        "CONTROLLER_STILL": "cli.pick.stillness.hint",
        "CONTROLLER_AWAY": "cli.pick.controllerAway.hint",
        "EXTENSION_DISCONNECTED": "cli.pick.err.extensionDisconnected.hint",
        "EXTENSION_OUTDATED": "cli.pick.err.extensionOutdated.hint",
        "TAB_NEEDS_REFRESH": "cli.pick.err.tabNeedsRefresh.hint",
        "RESTRICTED_PAGE": "cli.pick.err.restrictedPage.hint",
        "NO_BROWSER_TAB": "cli.pick.err.noBrowserTab.hint",
        "OBSCURED": "cli.pick.obscured.hint",
        "OBSCURED_BY_DOCK": "cli.pick.obscuredByDock.hint",
        "HIDDEN": "cli.pick.hidden.hint",
        "DISABLED": "cli.pick.disabled.hint",
        "OFFSCREEN": "cli.pick.offscreen.hint",
        "CHANGED_BY_PERSON": "cli.pick.changedByPerson.hint",
        "PERSON_BUSY": "cli.pick.personBusy.hint",
        "NO_SUCH_OPTION": "cli.pick.noSuchOption.hint",
        "VALUE_NOT_SET": "cli.pick.valueNotSet.hint",
        "UNKNOWN_SCROLL_AREA": "cli.pick.unknownScrollArea.hint",
        "NOT_SCROLLABLE": "cli.pick.notScrollable.hint",
        "SYSTEM_SHORTCUT": "cli.pick.systemShortcut.hint",
        "CLIPBOARD_FAILED": "cli.pick.clipboardFailed.hint",
        "SCREEN_LOCKED": "cli.go.screenLocked.hint",
        "STOPPED_BY_PERSON": "cli.go.stoppedByPerson.hint",
        "PROGRAM_FAILED": "cli.go.programFailed.hint",
        "UNSUPPORTED": "cli.go.notYet.hint",
        "TOO_MANY_ACTIONS": "cli.go.limit.hint",
        "TIME_LIMIT": "cli.go.limit.hint",
        "RULE_LIMIT": "cli.go.ruleLimit.hint",
        "NO_PROGRESS": "cli.go.noProgress.hint",
        "NOT_MET": "cli.go.notMet.hint",
    ]
    /// The hint for a refusal code that has no row above and no request-dependent wording.
    package static let fallbackRefusalHint = "cli.pick.notPickable.hint"

    // MARK: Lookups

    /// `pick <word>` names a subcommand (case-insensitive).
    package static func isSubcommand(_ word: String) -> Bool { subcommands.contains(word.lowercased()) }

    /// The command-table names of `pick` and its subcommands (`"pick"`, `"pick list"`, …).
    package static var commandNames: [String] { ["pick"] + subcommands.map { "pick " + $0 } }

    /// A list as the help and refusal lines show it.
    package static func listed(_ words: [String]) -> String { words.joined(separator: " · ") }
}
