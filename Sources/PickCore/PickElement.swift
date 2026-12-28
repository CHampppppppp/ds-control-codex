// PICK-PAD (design §2.2): the one element model both sources speak, and what PICK-AGENT will read. It is
// `browser-extension/PROTOCOL.md` §元素模型 plus `actions`; AX rects are global screen points (top-left origin,
// y downwards, the same space as `CGEvent` locations).
import DSConfig
import Foundation
import DSBase
import PAL

package struct PickElement: Equatable {
    /// The kinds of `PROTOCOL.md`; an AX role maps onto one of them (`AXReader.kind`).
    package enum Kind: String, CaseIterable { case link, button, input, select, toggle, other }
    /// What may be asked of the element. `press` and `menu` always work (a synthesized click is the fallback);
    /// `focus` only for fields; `increment` / `decrement` only where the app offers them.
    package enum Action: String, CaseIterable { case press, menu, focus, increment, decrement }

    /// "generation:sequence", as on the web side; a new read gives new ids.
    package var id: String
    package var kind: Kind
    /// ≤ 80 characters, may be empty (people pick by place, not by name).
    package var label: String
    package var rect: PickRect
    package var actions: [Action]
    package var valuePreview: String? = nil
    /// Non-truncated value (masked strictly to `"••••"` for secure password fields) for `dsctl pick show <id>`.
    package var fullValue: String? = nil
    /// Semantic UI state such as `"selected"`, `"checked"`, or `"unchecked"`.
    package var state: String? = nil

    /// The web source sends no `actions` (the extension stays as it is): they follow from `kind`.
    package static func webActions(kind: String) -> [Action] {
        switch Kind(rawValue: kind) ?? .other {
        case .input: [.focus, .press]
        default: [.press]
        }
    }

    /// Zero-width characters stripped and whitespace folded to single spaces: the one text normaliser of the AX reader.
    package static func fold(_ text: String) -> String {
        CLIPickElement.stripZeroWidth(text).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// `fold`, then at most `limit` characters (`limit - 1` and an ellipsis).
    package static func fold(_ text: String, limit: Int) -> String {
        let folded = fold(text)
        return folded.count > limit ? String(folded.prefix(limit - 1)) + "…" : folded
    }

    /// The web model's label rule: folded, at most 80 characters (79 and an ellipsis).
    package static func clip(_ text: String) -> String { fold(text, limit: 80) }
    /// XP-113: the memberwise initializer, for the App across the module boundary.
    package init(id: String, kind: Kind, label: String, rect: PickRect, actions: [Action], valuePreview: String? = nil, fullValue: String? = nil, state: String? = nil) {
        self.id = id; self.kind = kind; self.label = label; self.rect = rect; self.actions = actions; self.valuePreview = valuePreview; self.fullValue = fullValue; self.state = state
    }
}

/// One read of the front window (or of the menu it opened). Value type, handed to the main thread whole.
package struct PickSnapshot: Equatable {
    package var pid: ProcessID
    package var bundle: String?
    package var generation: Int
    /// The focused window's frame (or the menu's), global points.
    package var window: CGRect
    package var elements: [PickElement]
    /// Per element, the AX object it came from: the same number in a later read means the same object.
    package var identities: [Int]
    /// Per element, the AX object's own focus, when it is the focused element.
    package var focused: Int?
    package var stats: Stats
    /// True for the items of an opened context menu.
    package var menu = false
    /// Primary scroll container's vertical scroll bar fraction (`0.0` top … `1.0` bottom), when exposed.
    package var scrollVertical: Double? = nil
    /// Concise visible text from open sheets/dialogs/alerts, for post-action delta notice reporting.
    package var notices: [String] = []
    /// True when the window only exposed macOS window-frame buttons (close/minimize/zoom) and page/body content is not exposed yet.
    package var contentPending = false

    package struct Stats: Equatable {
        package var nodes = 0
        package var milliseconds = 0
        /// A call timed out or the total budget ran out: the elements are what was read before.
        package var timedOut = false
        /// The node cap stopped the walk.
        package var capped = false
        /// The Electron / Chromium switches were set on this read (only ever on the first entry into an app).
        package var switched = false
        /// The first read found nothing and this is the second one.
        package var retried = false
        /// Setting the Electron / Chromium switches was refused by the app (`stats.switched` is then false).
        package var switchRefused = false
        /// The window read when the focused one was missing: `"main"` or `"other"` (nil: the focused window, or a menu).
        package var windowSource: String? = nil
        /// This read is rooted at a menu that opened after a press, not at the window (`menuTitle`: its title, if any).
        package var rootedAtMenu = false
        package var menuTitle: String? = nil
        /// The menu this session was reading has closed; this read is the window again.
        package var leftMenu = false
        /// Nodes whose attributes could not be read: their whole subtree is missing from this read.
        package var droppedSubtrees = 0
        /// Elements whose action list could not be read (kept, without the actions they may have).
        package var unreadActions = 0
        /// The last re-read before giving up still found no content (empty, or window-frame buttons only), and it was used.
        package var acceptedPending = false
        /// XP-113: the memberwise initializer, for the App across the module boundary.
        package init(nodes: Int = 0, milliseconds: Int = 0, timedOut: Bool = false, capped: Bool = false, switched: Bool = false, retried: Bool = false, switchRefused: Bool = false, windowSource: String? = nil, rootedAtMenu: Bool = false, menuTitle: String? = nil, leftMenu: Bool = false, droppedSubtrees: Int = 0, unreadActions: Int = 0, acceptedPending: Bool = false) {
            self.nodes = nodes; self.milliseconds = milliseconds; self.timedOut = timedOut; self.capped = capped; self.switched = switched; self.retried = retried; self.switchRefused = switchRefused; self.windowSource = windowSource; self.rootedAtMenu = rootedAtMenu; self.menuTitle = menuTitle; self.leftMenu = leftMenu; self.droppedSubtrees = droppedSubtrees; self.unreadActions = unreadActions; self.acceptedPending = acceptedPending
        }
    }

    /// The geometry the overlay draws: equal geometry means nothing to redraw.
    package var rects: [PickRect] { elements.map(\.rect) }
    /// XP-113: the memberwise initializer, for the App across the module boundary.
    package init(pid: ProcessID, bundle: String? = nil, generation: Int, window: CGRect, elements: [PickElement], identities: [Int], focused: Int? = nil, stats: Stats, menu: Bool = false, scrollVertical: Double? = nil, notices: [String] = [], contentPending: Bool = false) {
        self.pid = pid; self.bundle = bundle; self.generation = generation; self.window = window; self.elements = elements; self.identities = identities; self.focused = focused; self.stats = stats; self.menu = menu; self.scrollVertical = scrollVertical; self.notices = notices; self.contentPending = contentPending
    }
}
