// PICK-EGO collaboration: the person's mouse and keyboard, as events (no polling). Every event the person makes reaches
// `onInput`; the Agent's own events (signed `Desktop.Sender.agent`: its clicks, keys and scrolls) do not. The controller's events
// (signed `.controller`) are the person's.
// Only that an event happened is passed on: never which key, never what was typed.
import AppKit
import Foundation

enum PickPersonInput {
    /// The kinds that count as the person using the computer.
    static let mask: NSEvent.EventTypeMask = [
        .mouseMoved, .leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseDragged, .rightMouseDragged,
        .otherMouseDragged, .scrollWheel, .keyDown,
    ]

    /// Watches every app's events and DS Control's own windows. Keep the returned monitors for as long as it should run.
    static func watch(_ onInput: @escaping () -> Void) -> [Any] {
        let global = NSEvent.addGlobalMonitorForEvents(matching: mask) { event in
            if isPerson(event) { onInput() }
        }
        let local = NSEvent.addLocalMonitorForEvents(matching: mask) { event in
            if isPerson(event) { onInput() }
            return event
        }
        return [global, local].compactMap { $0 }
    }

    /// Not the Agent's: not signed `.agent` by `Desktop`, and not the same kind the Agent sent a moment ago (in case
    /// the signature is lost on the way).
    static func isPerson(_ event: NSEvent) -> Bool {
        guard let cg = event.cgEvent else { return true }
        if Desktop.sender(of: cg) == .agent { return false }
        return !Desktop.agentPostedJustNow(cg.type)
    }
}
