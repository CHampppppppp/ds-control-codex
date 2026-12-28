// From what the desktop rules decided to what the pointer and keyboard are sent (XP-108). This is the part of the
// App's `Desktop.execute` that posted events, case for case; the rest of that function (the trigger wall, the
// notices, what the coordinator handles itself) stays with its owners.

import Foundation
import DSConfig
import PAL

package final class DeskOutput {
    package let keys: KeyOutput
    package let pointer: PointerOutput
    package var configuration: () -> Configuration
    /// Told what went wrong when the keyboard did not take something.
    package var notice: (String) -> Void = { _ in }

    package init(keys: KeyOutput, pointer: PointerOutput, configuration: @escaping () -> Configuration) {
        self.keys = keys; self.pointer = pointer; self.configuration = configuration
    }

    package static func button(_ mouse: DesktopInput.Mouse) -> MouseButton {
        mouse == .left ? .left : mouse == .right ? .right : .middle
    }
    /// The key and held modifiers a rule's key stands for. Switching windows is the configuration's own chord.
    package static func plan(_ key: DesktopInput.Key, configuration: Configuration) -> (Key, KeyModifiers) {
        KeyTable.chord(for: key) { let plan = configuration.macros["cmd_grave"]!; return (plan.key, plan.modifiers) }
    }

    private func report(_ result: KeyOutput.Result) {
        if case .failure(_, let message) = result { notice(message) }
    }

    /// Sends what one output asks of the pointer or the keyboard. False when the output asks neither: it is the
    /// caller's.
    @discardableResult package func execute(_ output: DesktopInput.Output) -> Bool {
        keys.dryRun = pointer.dryRun
        switch output {
        case .configured(_, let action, let down):
            guard let mouse = action.mouse else { return false }
            pointer.button(Self.button(mouse), down: down ?? true)
        case .mouse(let mouse, let down): pointer.button(Self.button(mouse), down: down)
        case .key(let key):
            if key == .window { report(keys.send(plan: configuration().macros["cmd_grave"]!)) }
            else { let (main, held) = Self.plan(key, configuration: configuration()); report(keys.send(key: main, modifiers: held)) }
        case .move(let x, let y): pointer.move(dx: x, dy: y)
        case .scroll(let x, let y): pointer.scroll(dx: x, dy: y)
        case .shortcut(let shortcut): report(keys.send(shortcut))
        default: return false
        }
        return true
    }
    package func execute(_ outputs: [DesktopInput.Output]) { for output in outputs { execute(output) } }
}
