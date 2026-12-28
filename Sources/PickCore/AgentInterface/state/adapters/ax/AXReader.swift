// PICK-PAD (design §2.2): one read of the front window. Walks down from the window, cuts every subtree that cannot be
// seen (outside the window, or scrolled out of an enclosing scroll area / list / outline / table), stops at the node
// cap or the total budget and keeps what it has. Pure over `AXTransport`; time comes from `clock`. Reads only.
// What could not be read is counted in the stats (spec 03: a read says what it missed). The text read is in AXTextWalk.swift.
import DSConfig
import Foundation
import DSBase
import PAL

package final class AXReader<T: AXTransport> {
    package struct Limits: Equatable {
        /// Nodes read at most in one walk (design: "建议 1500").
        package var nodeCap = 1500
        package var depth = 60
        /// Seconds for one whole read; past it the walk stops and the elements found so far are used.
        package var budget = 0.4
        /// XP-113: the memberwise initializer, for the App across the module boundary.
        package init(nodeCap: Int = 1500, depth: Int = 60, budget: Double = 0.4) {
            self.nodeCap = nodeCap; self.depth = depth; self.budget = budget
        }
    }

    /// One element found, with what the source needs to act on it.
    package struct Found {
        package var node: T.Node
        package var role: UIRole
        package var kind: PickElement.Kind
        package var label: String
        package var rect: CGRect
        package var actions: [PickElement.Action]
        package var hasPress: Bool
        package var hasShowMenu: Bool
        package var focused: Bool
        package var valuePreview: String? = nil
        package var fullValue: String? = nil
        package var state: String? = nil
        package var isWindowButton: Bool = false
        package var hasExplicitDescription: Bool = false
        /// Counted by role (not only by an action): wins over a same-sized action-only ancestor.
        package var listed: Bool
        /// The nearest enclosing scroll area, for telling whether a scroll moved anything.
        package var scrollArea: T.Node?
        /// XP-113: the memberwise initializer, for the App across the module boundary.
        package init(node: T.Node, role: UIRole, kind: PickElement.Kind, label: String, rect: CGRect, actions: [PickElement.Action], hasPress: Bool, hasShowMenu: Bool, focused: Bool, valuePreview: String? = nil, fullValue: String? = nil, state: String? = nil, isWindowButton: Bool = false, hasExplicitDescription: Bool = false, listed: Bool, scrollArea: T.Node? = nil) {
            self.node = node; self.role = role; self.kind = kind; self.label = label; self.rect = rect; self.actions = actions; self.hasPress = hasPress; self.hasShowMenu = hasShowMenu; self.focused = focused; self.valuePreview = valuePreview; self.fullValue = fullValue; self.state = state; self.isWindowButton = isWindowButton; self.hasExplicitDescription = hasExplicitDescription; self.listed = listed; self.scrollArea = scrollArea
        }
    }
    package struct Result {
        package var found: [Found] = []
        package var frame: CGRect = .null
        package var stats = PickSnapshot.Stats()
        package var scrollVertical: Double? = nil
        package var notices: [String] = []
        package var contentPending: Bool = false
        /// XP-113: the memberwise initializer, for the App across the module boundary.
        package init(found: [Found] = [], frame: CGRect = .null, stats: PickSnapshot.Stats = PickSnapshot.Stats(), scrollVertical: Double? = nil, notices: [String] = [], contentPending: Bool = false) {
            self.found = found; self.frame = frame; self.stats = stats; self.scrollVertical = scrollVertical; self.notices = notices; self.contentPending = contentPending
        }
    }

    package let transport: T
    package var limits: Limits
    package var clock: () -> Double

    package init(transport: T, limits: Limits = Limits(), clock: @escaping () -> Double = { Date().timeIntervalSinceReferenceDate }) {
        self.transport = transport; self.limits = limits; self.clock = clock
    }

    /// Reads `root` (a window or a menu). `screens`: what can be seen at all, global points.
    package func read(root: T.Node, screens: [CGRect]) -> Result {
        var walk = Walk(reader: self, screens: screens, start: clock())
        walk.visit(root, .init(clip: screens.reduce(CGRect.null) { $0.union($1) }))
        let windowArea = walk.result.frame.isNull ? 0 : walk.result.frame.width * walk.result.frame.height
        if windowArea > 0 {
            walk.result.found.removeAll { item in
                item.kind == .other && item.label.isEmpty && !item.focused
                    && (item.rect.width * item.rect.height) / windowArea >= 0.85
            }
        }
        walk.result.contentPending = !walk.result.found.isEmpty && walk.result.found.allSatisfy(\.isWindowButton)
        walk.result.stats.nodes = walk.nodes
        walk.result.stats.milliseconds = Int(((clock() - walk.start) * 1000).rounded())
        return walk.result
    }

    // MARK: shared by both walks

    /// The clip for a node's children; nil when the node is out of sight (its whole subtree goes). A null clip clips nothing.
    package func innerClip(_ frame: CGRect?, role: UIRole, clip: CGRect, depth: Int) -> CGRect? {
        guard let frame, frame.width > 0, frame.height > 0 else { return clip }
        var inner = clip
        if depth == 0 { inner = clip.isNull ? frame : clip.intersection(frame) }
        else if !clip.isNull, !frame.intersects(clip) { return nil }
        if AXRoles.clipping.contains(role) { inner = inner.isNull ? frame : inner.intersection(frame) }
        return inner
    }

    /// A list's on-screen rows when it says which they are, else every child.
    package func visibleChildren(_ node: T.Node, _ info: AXNodeInfo<T.Node>, role: UIRole) -> [T.Node] {
        if let attribute = AXRoles.visibleRows[role], let visible = try? transport.elements(node, attribute), !visible.isEmpty { return visible }
        return info.children
    }

    /// A scroll container's vertical scroll bar position (0 top … 1 bottom).
    package func scrollFraction(_ node: T.Node, role: UIRole) -> Double? {
        guard AXRoles.scrollableRoles.contains(role), let bar = try? transport.element(node, .verticalScrollBar) else { return nil }
        return try? transport.number(bar, .value)
    }

    // MARK: the element walk

    private struct Context {
        package var clip: CGRect
        package var depth = 0
        package var ancestor: Int? = nil
        package var rowIsElement = false
        package var scrollArea: T.Node? = nil
        package var inPanel = false
    }

    /// Texts gathered from a node's children (clipped, at most 2; unclipped, at most 12).
    private struct Gathered { var texts: [String] = []; var full: [String] = [] }

    private struct Walk {
        package let reader: AXReader
        package let screens: [CGRect]
        package let start: Double
        package var result = Result()
        package var nodes = 0
        package var stopped = false

        package var transport: T { reader.transport }

        /// Reads one node; nil when the walk stopped or the node did not answer (counted: its subtree is missing).
        package mutating func info(_ node: T.Node) -> AXNodeInfo<T.Node>? {
            guard !stopped else { return nil }
            if nodes >= reader.limits.nodeCap { result.stats.capped = true; stopped = true; return nil }
            if reader.clock() - start > reader.limits.budget { result.stats.timedOut = true; stopped = true; return nil }
            nodes += 1
            do { return try transport.info(node) } catch {
                if error as? AXCallError == .timeout { result.stats.timedOut = true }
                result.stats.droppedSubtrees += 1
                return nil
            }
        }

        /// Returns the node's text when it is static text (its parent may be named after it).
        @discardableResult
        package mutating func visit(_ node: T.Node, _ ctx: Context) -> String? {
            guard let info = info(node) else { return nil }
            let role = info.role ?? .unknown
            let inPanel = ctx.inPanel || (ctx.depth > 0 && AXRoles.isPanel(role: role, subrole: info.subrole))
            if ctx.depth == 0 { result.frame = info.frame.flatMap { $0.width > 0 && $0.height > 0 ? $0 : nil } ?? ctx.clip }
            guard let inner = reader.innerClip(info.frame, role: role, clip: ctx.clip, depth: ctx.depth) else { return nil }
            if result.scrollVertical == nil { result.scrollVertical = reader.scrollFraction(node, role: role) }
            let text = role == .staticText ? (info.value ?? info.title) : nil
            if inPanel, ctx.ancestor == nil { notice(info, role: role) }
            let own = place(candidate(node, info, role: role, ctx), ancestor: ctx.ancestor)

            guard ctx.depth < reader.limits.depth, role != .staticText else { return text }
            let foundBefore = result.found.count
            let inside = Context(clip: inner, depth: ctx.depth + 1, ancestor: own ?? ctx.ancestor,
                                 rowIsElement: role == .row ? own != nil : ctx.rowIsElement,
                                 scrollArea: role == .scrollArea ? node : ctx.scrollArea, inPanel: inPanel)
            let gathered = visitChildren(node, info, role: role, inside)
            let combined = gathered.texts.isEmpty ? nil : PickElement.clip(gathered.texts.joined(separator: " · "))
            if let own { nameFromChildren(own, combined: combined, gathered) }
            if ctx.depth > 0, own == nil, result.found.count - foundBefore == 1,
               pairRow(control: foundBefore, title: gathered.texts.first, height: info.frame?.height) { return nil }
            // Bubble descendant static text upward through non-element wrappers (e.g. SwiftUI AXRow -> AXCell -> AXGroup ->
            // AXStaticText), but stop at standalone elements so sibling/container elements don't inherit each other's labels.
            if let text, !PickElement.clip(text).isEmpty { return text }
            guard own == nil else { return nil }
            return [info.title, info.description, info.help].compactMap { $0 }.map(PickElement.clip).first { !$0.isEmpty } ?? combined
        }

        /// Visible text of an open sheet / dialog, for the post-action notice.
        private mutating func notice(_ info: AXNodeInfo<T.Node>, role: UIRole) {
            guard result.notices.count < 6, role == .staticText || role == .heading,
                  let line = [info.value, info.title, info.description].compactMap({ $0 }).map(PickElement.clip).first(where: { !$0.isEmpty }),
                  !result.notices.contains(line) else { return }
            result.notices.append(line)
        }

        private mutating func visitChildren(_ node: T.Node, _ info: AXNodeInfo<T.Node>, role: UIRole, _ inside: Context) -> Gathered {
            var gathered = Gathered()
            for child in reader.visibleChildren(node, info, role: role) {
                if let childText = visit(child, inside) {
                    let full = PickElement.fold(childText)
                    if !full.isEmpty, !gathered.full.contains(full), gathered.full.count < 12 { gathered.full.append(full) }
                    let clipped = PickElement.clip(childText)
                    if !clipped.isEmpty, !gathered.texts.contains(clipped), gathered.texts.count < 2 { gathered.texts.append(clipped) }
                }
                if stopped { break }
            }
            return gathered
        }

        /// An element without a name takes its children's text; a container keeps its unclipped text when longer.
        private mutating func nameFromChildren(_ own: Int, combined: String?, _ gathered: Gathered) {
            if result.found[own].label.isEmpty, let combined { result.found[own].label = combined }
            guard result.found[own].fullValue == nil, !gathered.full.isEmpty else { return }
            let joined = gathered.full.joined(separator: " · ")
            if joined.count > result.found[own].label.count + 4 {
                result.found[own].fullValue = CLIPickElement.maskedFullValue(joined, secure: false)
            }
        }

        // MARK: is it an element?

        private mutating func actionNames(_ node: T.Node) -> [UIAction] {
            do { return try transport.actions(node) } catch {
                if error as? AXCallError == .timeout { result.stats.timedOut = true }
                result.stats.unreadActions += 1
                return []
            }
        }

        private mutating func candidate(_ node: T.Node, _ info: AXNodeInfo<T.Node>, role: UIRole, _ ctx: Context) -> Found? {
            guard ctx.depth > 0, info.enabled != false, let frame = info.frame, frame.width > 0, frame.height > 0 else { return nil }
            let seen = frame.intersection(ctx.clip)
            guard !seen.isNull, seen.width >= 6, seen.height >= 6, screens.contains(where: { $0.intersects(seen) }) else { return nil }
            let actions = actionNames(node)
            let hasPress = actions.contains(.press), hasMenu = actions.contains(.showMenu)
            let listed = AXRoles.listed.contains(role)
            var counts = listed || (hasPress && !AXRoles.neverPress.contains(role))
            if !counts, !AXRoles.structural.contains(role) {
                counts = hasMenu || ((try? transport.isSettable(node, .focused)) ?? false)
            }
            // A cell is its own stop only when its row is not one, or when it can be pressed by itself.
            if role == .cell, ctx.rowIsElement, !hasPress { counts = false }
            guard counts else { return nil }
            let kind = AXRoles.kind(role: role, subrole: info.subrole)
            let secure = info.subrole == .secureTextField
            let naming = name(node, info, kind: kind, secure: secure)
            return Found(node: node, role: role, kind: kind, label: naming.label, rect: seen,
                         actions: AXRoles.actions(kind: kind, role: role, listed: listed, names: actions),
                         hasPress: hasPress, hasShowMenu: hasMenu, focused: info.focused == true,
                         valuePreview: kind == .input || kind == .select ? CLIPickElement.maskedValuePreview(info.value, secure: secure) : nil,
                         fullValue: naming.fullValue, state: AXRoles.state(kind: kind, info: info),
                         isWindowButton: info.subrole.map(AXRoles.windowButtonSubroles.contains) == true,
                         hasExplicitDescription: naming.explicit, listed: listed, scrollArea: ctx.scrollArea)
        }

        /// The name: a linked title element, title, description, placeholder, help, then the value (not for secrets).
        private func name(_ node: T.Node, _ info: AXNodeInfo<T.Node>, kind: PickElement.Kind, secure: Bool)
            -> (label: String, fullValue: String?, explicit: Bool) {
            let linked = linkedTitle(node, info, kind: kind)
            let explicit = linked != nil || !PickElement.fold(info.description ?? "").isEmpty
            let raw = [linked, info.title, info.description, info.placeholder, info.help, secure ? nil : info.value]
                .compactMap { $0 }.map(PickElement.fold).first { !$0.isEmpty } ?? ""
            let label = PickElement.clip(raw)
            let fullValue: String?
            if kind == .input || kind == .select { fullValue = CLIPickElement.maskedFullValue(info.value, secure: secure) }
            else if raw.count > label.count { fullValue = CLIPickElement.maskedFullValue(raw, secure: secure) }
            else { fullValue = nil }
            return (label, fullValue, explicit)
        }

        /// A control without its own title, named by the label element it links to (`UIAttribute.titleElement`).
        private func linkedTitle(_ node: T.Node, _ info: AXNodeInfo<T.Node>, kind: PickElement.Kind) -> String? {
            guard kind == .select || kind == .toggle || kind == .input,
                  ![info.title, info.description].compactMap({ $0 }).contains(where: { !PickElement.fold($0).isEmpty }),
                  let labelNode = try? transport.element(node, .titleElement),
                  let labelInfo = try? transport.info(labelNode) else { return nil }
            return [labelInfo.value, labelInfo.title, labelInfo.description].compactMap { $0 }.map(PickElement.fold).first { !$0.isEmpty }
        }

        /// Adds `found`, or merges it into its enclosing element when both are the same stop. The index it ended up at.
        private mutating func place(_ found: Found?, ancestor: Int?) -> Int? {
            guard let found else { return nil }
            guard let a = ancestor, AXRoles.overlap(result.found[a].rect, found.rect) >= AXRoles.sameStop else {
                result.found.append(found)
                return result.found.count - 1
            }
            let outer = result.found[a]
            if found.listed, !outer.listed {
                result.found[a] = found
                if found.label.isEmpty { result.found[a].label = outer.label }
                if found.state == nil { result.found[a].state = outer.state }
                result.found[a].focused = found.focused || outer.focused
            } else {
                if outer.label.isEmpty { result.found[a].label = found.label }
                if outer.state == nil { result.found[a].state = found.state }
                if found.focused { result.found[a].focused = true }
            }
            return a
        }

        /// Settings-row pairing: a compact row (no element itself, ≤ 160 pt high) holding static title text and exactly
        /// one setting control (`select` / `toggle` / `input`) whose own name is missing or merely repeats its value:
        /// the row's title becomes `label`, the current value stays in `valuePreview`. True when it paired.
        private mutating func pairRow(control index: Int, title raw: String?, height: CGFloat?) -> Bool {
            guard let raw, !raw.isEmpty, (height.map { $0 <= 160 } ?? true) else { return false }
            let title = raw.components(separatedBy: " · ").first ?? raw
            let control = result.found[index]
            guard control.kind == .select || control.kind == .toggle || control.kind == .input else { return false }
            if control.label.isEmpty || (control.valuePreview == control.label && title != control.label) {
                result.found[index].label = title
                return true
            }
            guard control.kind == .select, control.valuePreview == nil, !control.hasExplicitDescription, control.label != title else { return false }
            result.found[index].valuePreview = CLIPickElement.maskedValuePreview(control.label, secure: false)
            if control.fullValue == nil { result.found[index].fullValue = CLIPickElement.maskedFullValue(control.label, secure: false) }
            result.found[index].label = title
            return true
        }
    }
}
