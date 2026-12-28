// Where the scroll bar under the pointer is, through UI Automation, for DSApp's StickScroll: whether what the stick scrolls
// is at its end. On a thread of its own, made when it is first asked: the program asked may be slow to answer.
import Foundation
import PlatformWindows

final class WindowsScrollBar: @unchecked Sendable {
    private lazy var reader: (thread: WindowsTreeThread, tree: WindowsTree) = {
        let thread = WindowsTreeThread(name: "DS Control.scroll-end"), tree = WindowsTree(thread: thread)
        thread.async { tree.setDefaultTimeout(0.05) }
        return (thread, tree)
    }()
    /// On the engine; the answer comes on the reader's thread.
    func read(at point: CGPoint, vertical: Bool, _ answer: @escaping @Sendable (Double?) -> Void) {
        let tree = reader.tree
        reader.thread.async { answer(tree.scrolled(at: point, vertical: vertical)) }
    }
}
