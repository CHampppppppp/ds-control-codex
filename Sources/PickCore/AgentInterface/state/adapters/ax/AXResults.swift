// PICK-EGO (refactor-design §二, spec 03 "后端适配器"): what the AX adapter hands back. Every result says what was
// really done; a fallback, a refusal or a missing read-back is a field, never silent. Codes, not prose: the describer
// turns them into words through the locale dictionaries.
import Foundation
import DSBase
import PAL

/// One fallback the adapter took instead of the asked-for AX path.
package struct PickFallback: Equatable {
    package enum Code: String, Equatable {
        /// `AXFocused` could not be set: a real left click at the centre focused it.
        case clickToFocus = "click-to-focus"
        /// `AXPress` missing or failed: a real left click at the centre.
        case clickToPress = "click-to-press"
        /// `AXShowMenu` missing or failed: a real right click at the centre.
        case rightClickForMenu = "right-click-for-menu"
        /// `fill` could not set `AXValue` (see `reason`): typed with key events instead.
        case typedInsteadOfValue = "typed-instead-of-value"
    }
    package enum Reason: String, Equatable {
        case focusNotSettable = "focus-not-settable"
        case pressMissing = "press-missing"
        case pressFailed = "press-failed"
        case showMenuMissing = "show-menu-missing"
        case showMenuFailed = "show-menu-failed"
        case valueNotSettable = "value-not-settable"
        /// `AXValue` reported settable, but the app refused the write.
        case valueWriteRefused = "value-write-refused"
        /// The write was accepted but the field kept its old value.
        case valueWriteIgnored = "value-write-ignored"
    }
    package var code: Code
    package var reason: Reason
    /// The global point a synthesized click went to.
    package var point: CGPoint? = nil

    /// The diagnostic line kept in `PickOutcome.fallbackReason` (call log; not shown to people as is).
    package var diagnostic: String {
        let at = point.map { " at (\(Int($0.x.rounded())), \(Int($0.y.rounded())))" } ?? ""
        return "\(code.rawValue): \(reason.rawValue)\(at)"
    }
    /// XP-113: the memberwise initializer, for the App across the module boundary.
    package init(code: Code, reason: Reason, point: CGPoint? = nil) {
        self.code = code; self.reason = reason; self.point = point
    }
}

/// What ✕ / □ / an Agent action ended up doing.
package struct PickOutcome: Equatable {
    package enum Done: Equatable { case pressed, focused, menu, none }
    /// Why `done == .none`: the adapter did nothing, and says why.
    package enum NoneReason: String, Equatable {
        case notAnInput = "not-an-input"
        case stepFailed = "step-failed"
        /// Web content gives almost every node `AXShowMenu`, which opens the page's generic context menu: only a menu
        /// button's own menu is opened there.
        case webContentMenu = "web-content-menu"
        case showMenuMissing = "show-menu-missing"
        case showMenuFailed = "show-menu-failed"
        /// `AXShowMenu` succeeded but no menu with items showed up within `menuWait`.
        case menuNotSeen = "menu-not-seen"
        /// D1: the click a fallback needed would land on something else (`obscuredBy` says what).
        case obscured = "obscured"
        /// D1: the element's centre is on no screen.
        case offscreen = "offscreen"
    }
    package var done: Done
    /// The AX action was missing or failed: a synthesized click at the element's centre did it instead.
    package var fallback = false
    /// Diagnostic text of `fallbacks` (call log); kept for callers that read one string.
    package var fallbackReason: String? = nil
    /// Post-`fill`/`insert` read-back: `"exact"`, `"transformed"`, `"unchanged"`, or `"unverified"` (written or typed,
    /// but the field's value could not be read back: not known to be right).
    package var fillStatus: String? = nil
    /// Post-`fill`/`insert` masked value read back from the field (nil when it could not be read back).
    package var valuePreview: String? = nil
    /// The element is gone (stale identity).
    package var gone = false
    /// Every fallback taken, in order.
    package var fallbacks: [PickFallback] = []
    package var noneReason: NoneReason? = nil
    /// With `noneReason == .obscured`: what is on top (role and name).
    package var obscuredBy: String? = nil

    package init(done: Done, fallback: Bool = false, fallbackReason: String? = nil, fillStatus: String? = nil,
         valuePreview: String? = nil, gone: Bool = false, fallbacks: [PickFallback] = [], noneReason: NoneReason? = nil) {
        self.done = done; self.fallback = fallback || !fallbacks.isEmpty
        self.fallbackReason = fallbackReason ?? (fallbacks.isEmpty ? nil : fallbacks.map(\.diagnostic).joined(separator: "; "))
        self.fillStatus = fillStatus; self.valuePreview = valuePreview; self.gone = gone
        self.fallbacks = fallbacks; self.noneReason = noneReason
    }

    package static let staleElement = PickOutcome(done: .none, gone: true)
    package static func refused(_ reason: NoneReason) -> PickOutcome { PickOutcome(done: .none, noneReason: reason) }
}

/// Where a scroll area stands, from its scroll bars.
package struct PickScroll: Equatable {
    package var vertical: Double?, horizontal: Double?
    /// XP-113: the memberwise initializer, for the App across the module boundary.
    package init(vertical: Double? = nil, horizontal: Double? = nil) {
        self.vertical = vertical; self.horizontal = horizontal
    }
}

/// The one writer of the adapter (invariant "读取不改变界面"): turning on an Electron / Chromium app's accessibility
/// tree. Done once per app, when a target is bound (`open` / `prepare`), and reported.
package enum PickPrepareResult: Equatable {
    /// Not a web-engine app: nothing to turn on.
    case notNeeded
    /// Turned on earlier for this app.
    case alreadyDone
    /// Turned on now (`accepted`: the app accepted both writes).
    case switched(accepted: Bool)
}

/// A single-element check: is the element still there, and where.
package enum PickProbe: Equatable {
    case live(PickRect)
    /// The identity is not in this session's last read.
    case unknownIdentity
    /// The window that was read is no longer the front window.
    case windowChanged
    /// The element no longer answers (destroyed).
    case gone
    case disabled
    /// Out of every screen, or a sliver under 6 points.
    case outOfSight
}

/// D1 (refactor-design §三): one AX hit test at the element's centre, no waiting, no retries.
package enum AXHitResult: Equatable {
    /// The element (or something inside it, or a same-sized wrapper) is what a click at `point` reaches.
    case ok(CGPoint)
    /// Something else is on top there: short description (role and name) of what.
    case obscured(by: String)
    /// The centre is on no screen.
    case offscreen
    /// The test could not be made: `reason` is a code (`unknown-identity`, `no-element-at-point`, `hit-test-failed`).
    case failed(reason: String)
}
