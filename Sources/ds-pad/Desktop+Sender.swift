// GO-1 (PICK-GO §输入只走一条路): one input layer for the controller and the Agent. Every event `Desktop` sends is
// signed with who sent it, so the person's own mouse and keyboard can be told apart from the Agent's
// (`PickPersonInput`); the Agent's keys go through their own `KeyboardOutput`, its pointer through the same
// `mouseButton` / `moveCursor` / `scroll` as the sticks.
import CoreGraphics
import Foundation
import PlatformMac

extension Desktop {
    /// Who an event is from, written into `eventSourceUserData`. The Agent keeps pick's old mark ("DSPI").
    enum Sender: Int64 {
        case controller = 0x4453_5043 // "DSPC"
        case agent = 0x4453_5049 // "DSPI"
    }
    static func sign(_ event: CGEvent, _ sender: Sender) {
        event.setIntegerValueField(.eventSourceUserData, value: sender.rawValue)
    }
    static func sender(of event: CGEvent) -> Sender? {
        Sender(rawValue: event.getIntegerValueField(.eventSourceUserData))
    }

    /// The Agent's gate. Pick decides before it sends (`CONTROLLER_AWAY`, at admission and where an action is
    /// released), and an action it lets through is sent: open, as before GO-1.
    static var agentOutputAllowed: () -> Bool = { true }
    static func gate(_ sender: Sender) -> () -> Bool { sender == .agent ? agentOutputAllowed : outputAllowed }

    /// When each kind of Agent event was last sent (per kind, so the Agent's key press right after the person's click
    /// does not hide the click).
    private(set) static var agentPosted: [CGEventType.RawValue: Double] = [:]
    static func recordAgentPost(_ type: CGEventType, at time: Double = AppEngine.clock.now) { agentPosted[type.rawValue] = time }
    /// The Agent sent an event of this kind within the last 50 ms (a second check, for an event whose mark was lost).
    static func agentPostedJustNow(_ type: CGEventType, now: Double = AppEngine.clock.now) -> Bool {
        guard let posted = agentPosted[type.rawValue] else { return false }
        return abs(now - posted) < 0.05
    }
    #if DEBUG
    static func resetAgentPostsForTests() { agentPosted = [:] }
    #endif

    /// Puts the cursor somewhere without a move event (nothing under the way is hovered); tests swap it.
    static var warp: (CGPoint) -> Void = { LiveEvents.warp($0); CGAssociateMouseAndMouseCursorPosition(1) }

    /// How a scroll at a point reaches it: whether the window server hands a scroll event to its own location without
    /// the cursor there differs between apps. `warpCursor` puts the cursor there for the scroll and back.
    enum ScrollDelivery: String { case atLocation, warpCursor }

    /// The Agent's keyboard: the same transactions as the controller's, signed `.agent`, its own held state.
    static let agentKeyboard = KeyboardOutput(post: { try Desktop.submit($0, as: .agent) })
    /// The Agent's pointer (XP-108 × GO-1): DSRuntime's `PointerOutput` like the controller's, its events signed
    /// `.agent` through the Agent's gate, every press a single click, scrolls placed at their point, no handoff, and
    /// never held back by `--dry-run`. Its buttons are its own; `releaseMouseButtons` lets go of both.
    static let agentPointer: PointerOutput = {
        let injector = MacInjector(source: source, makeButton: { createMouseEvent($0, $1, $2, $3) }, post: { try Desktop.submit($0, as: .agent) })
        injector.placesScrolls = true
        let pointer = PointerOutput(injector: injector, clock: AppEngine.clock, bounds: { screenBounds() })
        pointer.location = { cursorLocation() }
        pointer.countsClicks = false
        return pointer
    }()
}

extension PickDragPointer {

    static let live = PickDragPointer(
        cursor: { Desktop.cursorLocation() },
        // An Agent move never hands the controller to the other Mac; with the button held it goes out as a drag event.
        move: { Desktop.moveCursor(to: $0, as: .agent, handoff: false) },
        button: { down, point in Desktop.mouseButton(.left, down: down, at: point, as: .agent) },
        escape: { PickInput.escape() },
        warp: { Desktop.warp($0) }
    )
}
