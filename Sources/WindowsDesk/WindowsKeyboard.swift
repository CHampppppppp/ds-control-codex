// What the floating keyboard (KeyboardPage, DSApp) needs of Windows: the input method in front and where the text cursor is.
import DSApp
import DSBase
import DSRuntime
import Foundation
import PAL
import PlatformWindows

/// On the engine.
package final class WindowsKeyboard {
    package init() {}
    package var parts: KeyboardParts {
        KeyboardParts(switchInput: { service in WindowsLanguage.toggle { service.send([PadKeyboardService.shiftCodes[0]]) } },
                      inputSource: { WindowsLanguage.current() }, caret: { [self] in WindowsLanguage.caret() ?? focusedText() })
    }

    /// Browsers and newer programs keep their cursor to themselves: their accessibility tree says where it is, or at
    /// least where the field is (its bottom edge then). Asked only when the keyboard opens; a program that does not answer
    /// in a quarter second is not waited for.
    private lazy var tree: (WindowsTreeThread, WindowsTree) = {
        let thread = WindowsTreeThread(name: "DS Control.keyboard-tree"), tree = WindowsTree(thread: thread)
        thread.async { tree.setDefaultTimeout(0.25) }
        return (thread, tree)
    }()
    private func focusedText() -> CGRect? {
        let (thread, tree) = self.tree, answer = Lock(initialState: CGRect?.none), done = DispatchSemaphore(value: 0)
        thread.async {
            let found = tree.caret()
            answer.withLock { $0 = found.map { $0.exact ? $0.rect : CGRect(x: $0.rect.minX, y: $0.rect.maxY - 1, width: $0.rect.width, height: 1) } }
            done.signal()
        }
        return done.wait(timeout: .now() + 0.3) == .success ? answer.withLock { $0 } : nil
    }
}
