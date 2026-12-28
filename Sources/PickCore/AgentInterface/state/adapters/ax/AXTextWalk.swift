// PICK-AGENT `pick read`: structured visible text of a window (headings, text, fields, toggles), open sheets /
// popovers / dialogs first. Same clipping, visible-row and scroll rules as the element walk (`AXReader`). Reads only.
import DSConfig
import Foundation
import DSBase
import PAL

extension AXReader {
    /// Reads structured visible text from `root` (including non-interactive labels, checklist rows, and open sheets/popovers).
    package func readText(root: T.Node, screens: [CGRect]) -> (lines: [CLIPickTextLine], panelLines: Int) {
        let res = readTextWithScroll(root: root, screens: screens)
        return (res.lines, res.panelLines)
    }

    package func readTextWithScroll(root: T.Node, screens: [CGRect]) -> (lines: [CLIPickTextLine], panelLines: Int, scrollVertical: Double?) {
        let walk = textWalk(root: root, screens: screens)
        return (walk.lines, walk.panelLines, walk.scrollVertical)
    }

    /// The whole text walk, with what it missed (`droppedSubtrees`) and whether it stopped early (`stopped`).
    package func textWalk(root: T.Node, screens: [CGRect]) -> AXTextWalk<T> {
        var walk = AXTextWalk(reader: self, start: clock())
        let screenUnion = screens.reduce(CGRect.null) { $0.union($1) }
        // First collect any open sheets/popovers/dialogs so checklist/modal content appears at the top.
        var panels: [(node: T.Node, isAlert: Bool)] = []
        walk.collectPanels(root, depth: 0, into: &panels)
        for panel in panels {
            walk.visit(panel.node, clip: screenUnion, depth: 0, inPanel: true, inAlert: panel.isAlert)
            walk.visited.insert(panel.node)
        }
        walk.panelLines = walk.lines.count
        walk.visit(root, clip: screenUnion, depth: 0, inPanel: false, inAlert: false)
        return walk
    }
}

/// One line a leaf role gives, or why it gives none.
package enum AXTextLeaf: Equatable {
    case line(kind: String, text: String)
    /// A leaf with nothing to say: not descended into.
    case empty
    /// Not a leaf (or a heading without text): read its children.
    case descend

    /// The first of `texts` with something in it, folded.
    package static func first(_ texts: [String?]) -> String {
        texts.compactMap { $0 }.map(PickElement.fold).first { !$0.isEmpty } ?? ""
    }

    package static func of<N>(role: UIRole, info: AXNodeInfo<N>, alert: Bool) -> AXTextLeaf {
        switch role {
        case .heading:
            let text = first([info.title, info.value, info.description])
            return text.isEmpty ? .descend : .line(kind: "heading", text: text)
        case .staticText:
            let text = first([info.value, info.title, info.description])
            return text.isEmpty ? .empty : .line(kind: alert ? "alert" : "text", text: text)
        case .textField, .textArea, .comboBox, .searchField:
            let label = first([info.title, info.description, info.placeholder, info.help])
            let value = CLIPickElement.maskedFullValue(info.value, secure: info.subrole == .secureTextField).map { "= " + PickElement.fold($0) }
            let text = [label.isEmpty ? nil : label, value].compactMap { $0 }.joined(separator: " ")
            return text.isEmpty ? .empty : .line(kind: "field", text: text)
        case .popUpButton:
            let label = first([info.description, info.title, info.help])
            let value = info.value.map(PickElement.fold) ?? ""
            let text = !label.isEmpty && !value.isEmpty && label != value ? "\(label) = \(value)" : (value.isEmpty ? label : value)
            return text.isEmpty ? .empty : .line(kind: "field", text: text)
        case .checkBox, .radioButton:
            let state = info.numericValue.map { $0 != 0 ? "[checked]" : "[unchecked]" } ?? ""
            let text = [first([info.title, info.description, info.help]), state].filter { !$0.isEmpty }.joined(separator: " ")
            return text.isEmpty ? .empty : .line(kind: "item", text: text)
        default:
            return .descend
        }
    }
}

package struct AXTextWalk<T: AXTransport> {
    package let reader: AXReader<T>
    package let start: Double
    package var lines: [CLIPickTextLine] = []
    package var panelLines = 0
    /// Nodes that did not answer: their subtrees are missing from the text.
    package var droppedSubtrees = 0
    package var visited: Set<T.Node> = []
    package var scrollVertical: Double? = nil
    package var nodes = 0
    package var stopped = false

    package var transport: T { reader.transport }
    package var nodeCap: Int { max(reader.limits.nodeCap, 2500) }
    package var budget: Double { max(reader.limits.budget, 0.5) }

    private mutating func push(kind: String, text raw: String, inPanel: Bool) {
        guard lines.count < AXRoles.textReadMaxLines else { stopped = true; return }
        let clipped = PickElement.fold(raw, limit: AXRoles.textReadMaxLineChars)
        guard !clipped.isEmpty else { return }
        if let last = lines.last, last.text == clipped, last.inPanel == inPanel { return }
        lines.append(CLIPickTextLine(kind: kind, text: clipped, inPanel: inPanel))
    }

    package mutating func collectPanels(_ node: T.Node, depth: Int, into panels: inout [(node: T.Node, isAlert: Bool)]) {
        guard depth <= 12, panels.count < 8, let info = try? transport.info(node) else { return }
        let role = info.role ?? .unknown
        if depth > 0, AXRoles.isPanel(role: role, subrole: info.subrole) {
            panels.append((node, AXRoles.isAlert(role: role, subrole: info.subrole)))
            return
        }
        for child in info.children { collectPanels(child, depth: depth + 1, into: &panels) }
    }

    package mutating func visit(_ node: T.Node, clip: CGRect, depth: Int, inPanel: Bool, inAlert: Bool) {
        guard !stopped, !visited.contains(node) else { return }
        if nodes >= nodeCap || reader.clock() - start > budget { stopped = true; return }
        nodes += 1
        guard let info = try? transport.info(node) else { droppedSubtrees += 1; return }
        let role = info.role ?? .unknown
        let alert = inAlert || AXRoles.isAlert(role: role, subrole: info.subrole)
        guard let inner = reader.innerClip(info.frame, role: role, clip: clip, depth: depth) else { return }
        if scrollVertical == nil { scrollVertical = reader.scrollFraction(node, role: role) }
        switch AXTextLeaf.of(role: role, info: info, alert: alert) {
        case .line(let kind, let text): push(kind: kind, text: text, inPanel: inPanel); visited.insert(node); return
        case .empty: visited.insert(node); return
        case .descend: break
        }
        guard depth < reader.limits.depth else { return }
        for child in reader.visibleChildren(node, info, role: role) {
            visit(child, clip: inner, depth: depth + 1, inPanel: inPanel, inAlert: alert)
            if stopped { break }
        }
    }
    /// XP-113: the memberwise initializer, for the App across the module boundary.
    package init(reader: AXReader<T>, start: Double, lines: [CLIPickTextLine] = [], panelLines: Int = 0, droppedSubtrees: Int = 0, visited: Set<T.Node> = [], scrollVertical: Double? = nil, nodes: Int = 0, stopped: Bool = false) {
        self.reader = reader; self.start = start; self.lines = lines; self.panelLines = panelLines; self.droppedSubtrees = droppedSubtrees; self.visited = visited; self.scrollVertical = scrollVertical; self.nodes = nodes; self.stopped = stopped
    }
}
