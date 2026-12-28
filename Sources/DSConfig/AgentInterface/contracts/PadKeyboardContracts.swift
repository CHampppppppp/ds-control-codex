import Foundation

/// X2 (GH#4): what `dsctl keyboard open|close|type` and the App say to each other (`PadKeyboardCommands`).
/// What the App says about its keyboard.
package struct CLIPadKeyboardState: Equatable {
    package var open: Bool
    /// Before this call.
    package var wasOpen: Bool
    /// Why it would not open: `ownWindow` (DS Control's own page is in front), `voice` (voice input holds the controller).
    package var refused: String?
    /// The app the keys go to (its name).
    package var app: String?
    /// The system's input source now (`ABC`, `Pinyin - Simplified`), and whether it composes (an input method).
    package var input: String
    package var inputMethod: Bool
    /// Placed by the text field (under it, or over it when there is no room under) or at the bottom of the screen.
    package var byField: Bool
    /// KBD-SHIFT 补: where the person (or the Agent) put it last on this screen, not by the field.
    package var remembered: Bool
    /// KBD-MORE: how big it is drawn, in percent (100: the page's own size).
    package var scale: Int
    /// KBD-SHIFT: the emoji page is up (else the letters), and its recent row, most used first.
    package var emojiPage: Bool
    package var recent: [String]
    package init(open: Bool, wasOpen: Bool, refused: String? = nil, app: String?, input: String, inputMethod: Bool, byField: Bool,
                 remembered: Bool = false, scale: Int = 100, emojiPage: Bool = false, recent: [String] = []) {
        self.open = open; self.wasOpen = wasOpen; self.refused = refused; self.app = app; self.input = input
        self.inputMethod = inputMethod; self.byField = byField; self.remembered = remembered; self.scale = scale; self.emojiPage = emojiPage; self.recent = recent
    }
}

package struct CLIPadKeyboardTyped: Equatable {
    package var state: CLIPadKeyboardState
    /// Characters typed on a cap; characters the keyboard has no cap for, entered as text; KBD-SHIFT: emoji typed on the
    /// emoji page's caps.
    package var keys: Int, asText: Int, emoji: Int
    package init(state: CLIPadKeyboardState, keys: Int, asText: Int, emoji: Int = 0) {
        self.state = state; self.keys = keys; self.asText = asText; self.emoji = emoji
    }
}

/// KBD-SHIFT 补: `dsctl keyboard move <way> [<points>]` and `dsctl keyboard move default`.
package struct CLIPadKeyboardMoved: Equatable {
    package var state: CLIPadKeyboardState
    /// It went somewhere (false: already there, or held at the edge); `edge`: a side of the screen held it back;
    /// `reset`: back to where it opens by default, the place forgotten.
    package var moved: Bool, edge: Bool, reset: Bool
    package init(state: CLIPadKeyboardState, moved: Bool, edge: Bool, reset: Bool = false) {
        self.state = state; self.moved = moved; self.edge = edge; self.reset = reset
    }
}

/// KBD-MORE: `dsctl keyboard size <percent>` and `dsctl keyboard size default`.
package struct CLIPadKeyboardSized: Equatable {
    package var state: CLIPadKeyboardState
    /// It changed size (false: it was that size already); `limit`: as big (or small) as it goes on this screen, short of
    /// what was asked; `reset`: back to this screen's own size, the person's forgotten.
    package var changed: Bool, limit: Bool, reset: Bool
    package init(state: CLIPadKeyboardState, changed: Bool, limit: Bool, reset: Bool = false) {
        self.state = state; self.changed = changed; self.limit = limit; self.reset = reset
    }
}

/// KBD-SHIFT: `dsctl keyboard page emoji|letters`.
package struct CLIPadKeyboardTurned: Equatable {
    package var state: CLIPadKeyboardState
    /// False: that page was already up.
    package var turned: Bool
    package init(state: CLIPadKeyboardState, turned: Bool) { self.state = state; self.turned = turned }
}

package struct CLIPadKeyboardSwitched: Equatable {
    package var state: CLIPadKeyboardState
    /// False: there was no other input source to go to.
    package var switched: Bool
    package init(state: CLIPadKeyboardState, switched: Bool) { self.state = state; self.switched = switched }
}

package protocol CLIPadKeyboardService {
    func keyboardOpen(_ done: @escaping (CLIPadKeyboardState) -> Void)
    func keyboardClose(_ done: @escaping (CLIPadKeyboardState) -> Void)
    /// Opens the keyboard if needed and presses its 中/英 cap.
    func keyboardLang(_ done: @escaping (CLIPadKeyboardSwitched) -> Void)
    /// Opens the keyboard if needed and types `text` through it, one cap at a time.
    func keyboardType(_ text: String, _ done: @escaping (CLIPadKeyboardTyped) -> Void)
    /// KBD-SHIFT: opens the keyboard if needed and turns to its emoji page (true) or its letters (false), as Options does.
    func keyboardPage(emoji: Bool, _ done: @escaping (CLIPadKeyboardTurned) -> Void)
    /// KBD-SHIFT 补: opens the keyboard if needed and moves it `points` that way (`way` up/down/left/right), or (`way`
    /// nil) back to where it opens by default.
    func keyboardMove(_ way: String?, points: Double, _ done: @escaping (CLIPadKeyboardMoved) -> Void)
    /// KBD-MORE: opens the keyboard if needed and draws it `percent` big (80…200), or (nil) this screen's own size.
    func keyboardSize(_ percent: Int?, _ done: @escaping (CLIPadKeyboardSized) -> Void)
}
