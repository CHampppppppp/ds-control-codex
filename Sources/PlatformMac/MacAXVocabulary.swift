// The macOS side of the interface tree's vocabulary (design.md §3.6, XP-113): PAL's neutral roles, subroles, actions,
// attributes and notifications against the AX names (`AXRoleConstants.h`, `AXActionConstants.h`,
// `AXAttributeConstants.h`, `AXNotificationConstants.h`). The neutral names are the AX names without their prefix,
// so the table is that rule plus the list of names the shared code uses; a name the system reports that is not in the
// list still maps (an app's own role reads as itself, without the prefix), as it did before.
//
import PAL

public enum MacAXVocabulary {
    /// Every neutral name the shared code uses, by kind. `MacAXVocabularyTests` checks each maps to its AX name and back.
    public static let roles: [UIRole] = [
        .button, .link, .textField, .textArea, .searchField, .comboBox, .checkBox, .radioButton, .popUpButton, .menuButton,
        .menuItem, .tab, .row, .cell, .column, .slider, .incrementor, .disclosureTriangle, .colorWell, .valueIndicator,
        .application, .window, .sheet, .drawer, .popover, .menuBar, .menu, .toolbar, .scrollArea, .scrollBar, .webArea,
        .splitter, .group, .staticText, .image, .heading, .listMarker, .list, .outline, .table, .browser, .tabGroup,
        .radioGroup, .splitGroup, .layoutArea, .unknown,
    ]
    public static let subroles: [UISubrole] = [
        .dialog, .systemDialog, .floatingWindow, .sheet, .alert, .closeButton, .minimizeButton, .zoomButton, .fullScreenButton,
        .secureTextField,
    ]
    public static let actions: [UIAction] = [.press, .showMenu, .increment, .decrement]
    public static let attributes: [UIAttribute] = [
        .role, .subrole, .position, .size, .children, .parent, .title, .description, .help, .value, .placeholderValue, .enabled,
        .focused, .selected, .titleElement, .selectedTextRange, .windows, .focusedWindow, .mainWindow, .menuBar, .focusedElement,
        .visibleRows, .visibleChildren, .verticalScrollBar, .horizontalScrollBar, .enhancedUserInterface, .manualAccessibility,
    ]
    public static let notifications: [UINotification] = [
        .focusedElementChanged, .created, .destroyed, .menuOpened, .menuClosed, .windowCreated, .windowMoved, .windowResized,
        .focusedWindowChanged, .mainWindowChanged, .layoutChanged, .selectedChildrenChanged, .selectedRowsChanged, .rowCountChanged,
    ]

    static let prefix = "AX"
    static func ax(_ name: String) -> String { prefix + name }
    static func neutral(_ name: String) -> String { name.hasPrefix(prefix) ? String(name.dropFirst(prefix.count)) : name }

    public static func ax(_ role: UIRole) -> String { ax(role.rawValue) }
    public static func ax(_ subrole: UISubrole) -> String { ax(subrole.rawValue) }
    public static func ax(_ action: UIAction) -> String { ax(action.rawValue) }
    public static func ax(_ attribute: UIAttribute) -> String { ax(attribute.rawValue) }
    public static func ax(_ notification: UINotification) -> String { ax(notification.rawValue) }

    public static func role(_ ax: String) -> UIRole { UIRole(rawValue: neutral(ax)) }
    public static func subrole(_ ax: String) -> UISubrole { UISubrole(rawValue: neutral(ax)) }
    public static func action(_ ax: String) -> UIAction { UIAction(rawValue: neutral(ax)) }
    public static func attribute(_ ax: String) -> UIAttribute { UIAttribute(rawValue: neutral(ax)) }
    public static func notification(_ ax: String) -> UINotification { UINotification(rawValue: neutral(ax)) }
}
