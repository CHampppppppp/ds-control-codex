// PICK-PAD (design §2.2): what counts as an element, from its role. The same rules for every app: no app or site names.
// XP-113: in PAL's neutral vocabulary (`UIRole`, `UISubrole`, `UIAction`); PlatformMac maps the AX names to it.
import Foundation
import DSBase
import PAL

package enum AXRoles {
    /// Controls: always an element, named or not.
    package static let listed: Set<UIRole> = [.button, .link, .textField, .textArea, .comboBox, .checkBox, .radioButton, .popUpButton,
                                      .menuButton, .menuItem, .tab, .row, .cell, .slider, .disclosureTriangle, .incrementor, .colorWell]
    /// Windows, bars and areas: never an element, whatever actions they report.
    package static let neverPress: Set<UIRole> = [.window, .menuBar, .scrollArea, .scrollBar, .webArea, .splitter, .application, .sheet, .drawer]
    /// Containers, text and decoration (grouping, text and image roles): an element only when they can be pressed. A
    /// context-menu action alone does not make one: web content commonly reports "show menu" on every node.
    package static let structural: Set<UIRole> = neverPress.union([.group, .staticText, .image, .list, .outline, .table, .toolbar, .heading,
                                                           .listMarker, .tabGroup, .radioGroup, .splitGroup, .layoutArea, .unknown,
                                                           .browser, .column, .valueIndicator])
    /// Whatever lies outside these frames is scrolled out of sight, even inside the window.
    package static let clipping: Set<UIRole> = [.scrollArea, .list, .outline, .table, .browser, .webArea]
    /// Lists that can say which of their children are on screen.
    package static let visibleRows: [UIRole: UIAttribute] = [.table: .visibleRows, .outline: .visibleRows, .list: .visibleChildren]
    /// An inner element this alike its enclosing element is the same stop (a group wrapping a button).
    package static let sameStop = 0.85
    package static let panelRoles: Set<UIRole> = [.sheet, .popover, .drawer]
    package static let panelSubroles: Set<UISubrole> = [.dialog, .floatingWindow, .systemDialog, .sheet, .alert]
    package static let alertSubroles: Set<UISubrole> = [.dialog, .systemDialog, .sheet, .alert]
    package static let windowButtonSubroles: Set<UISubrole> = [.closeButton, .minimizeButton, .zoomButton, .fullScreenButton]
    package static let scrollableRoles: Set<UIRole> = [.scrollArea, .table, .outline, .list]
    package static let textReadMaxLines = 400
    package static let textReadMaxLineChars = 600

    package static func isPanel(role: UIRole, subrole: UISubrole?) -> Bool {
        panelRoles.contains(role) || subrole.map(panelSubroles.contains) == true
    }

    package static func isAlert(role: UIRole, subrole: UISubrole?) -> Bool {
        role == .sheet || subrole.map(alertSubroles.contains) == true
    }

    package static func kind(role: UIRole, subrole: UISubrole?) -> PickElement.Kind {
        switch role {
        case .link: .link
        case .textField, .textArea, .comboBox, .searchField: .input
        case .popUpButton: .select
        case .checkBox, .radioButton: .toggle
        case .button, .menuButton, .menuItem, .tab, .disclosureTriangle, .incrementor, .colorWell: .button
        default: .other
        }
    }

    /// What may be asked of an element, from its kind and the actions it reports.
    package static func actions(kind: PickElement.Kind, role: UIRole, listed: Bool, names: [UIAction]) -> [PickElement.Action] {
        let hasPress = names.contains(.press), hasMenu = names.contains(.showMenu)
        let steps = names.contains(.increment) || names.contains(.decrement)
        var model: [PickElement.Action] = []
        if kind == .input { model = [.focus, .press] }
        else if (role == .slider || role == .incrementor) && !hasPress && steps { model = [] }   // only its steps
        else if !listed && !hasPress && hasMenu { model = [.menu] }
        else { model = [.press] }
        if names.contains(.increment) { model.append(.increment) }
        if names.contains(.decrement) { model.append(.decrement) }
        return model
    }

    /// `checked` / `unchecked` for a toggle with a numeric value, `selected` for a selected node.
    package static func state<N>(kind: PickElement.Kind, info: AXNodeInfo<N>) -> String? {
        if kind == .toggle, let number = info.numericValue { return number != 0 ? "checked" : "unchecked" }
        return info.selected == true ? "selected" : nil
    }

    /// How alike two rectangles are: shared area over the larger one's.
    package static func overlap(_ a: CGRect, _ b: CGRect) -> Double {
        let shared = a.intersection(b)
        guard !shared.isNull else { return 0 }
        let larger = max(a.width * a.height, b.width * b.height)
        return larger > 0 ? Double(shared.width * shared.height / larger) : 0
    }
}
