// XP-113: the interface tree is PAL's (`UITreeTransport`, `UINodeInfo`, `UITreeError`); the pick code and its tests
// call them by the names they had when the tree was macOS's accessibility tree.
import PAL

package typealias AXNodeInfo<Node> = UINodeInfo<Node>
package typealias AXCallError = UITreeError
package typealias AXTransport = UITreeTransport
