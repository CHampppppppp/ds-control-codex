// The interface tree (design.md §3.6, XP-113): what the Agent reads and acts on in other programs' windows. The shared
// reading code speaks this vocabulary; each system maps its own to it (macOS: AX names, PlatformMac's
// `MacAXVocabulary`; Windows: UI Automation control types and patterns). The names are the AX names without their
// `AX` prefix because a role's name reaches the Agent ("obscured by Button …"): what the Agent sees on macOS stays
// the same, and the Windows mapping gives the same words.
//
// XP-011 (gate.md) settled three things a system's transport must do, recorded where they apply below:
// "press" means what it means on macOS (see `UIAction.press`); a subtree is read in one cached round trip, only what is
// on screen (`UITreeTransport.info`); a timeout bounds one unanswered call, not a whole read (`setDefaultTimeout`).
import Foundation
import DSBase

/// What an element is: a button, a link, a text field, a window, a scroll area…
public struct UIRole: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    // Controls.
    public static let button = Self(rawValue: "Button"), link = Self(rawValue: "Link")
    public static let textField = Self(rawValue: "TextField"), textArea = Self(rawValue: "TextArea")
    public static let searchField = Self(rawValue: "SearchField"), comboBox = Self(rawValue: "ComboBox")
    public static let checkBox = Self(rawValue: "CheckBox"), radioButton = Self(rawValue: "RadioButton")
    public static let popUpButton = Self(rawValue: "PopUpButton"), menuButton = Self(rawValue: "MenuButton")
    public static let menuItem = Self(rawValue: "MenuItem"), tab = Self(rawValue: "Tab")
    public static let row = Self(rawValue: "Row"), cell = Self(rawValue: "Cell"), column = Self(rawValue: "Column")
    public static let slider = Self(rawValue: "Slider"), incrementor = Self(rawValue: "Incrementor")
    public static let disclosureTriangle = Self(rawValue: "DisclosureTriangle"), colorWell = Self(rawValue: "ColorWell")
    public static let valueIndicator = Self(rawValue: "ValueIndicator")
    // Windows, bars and areas.
    public static let application = Self(rawValue: "Application"), window = Self(rawValue: "Window")
    public static let sheet = Self(rawValue: "Sheet"), drawer = Self(rawValue: "Drawer"), popover = Self(rawValue: "Popover")
    public static let menuBar = Self(rawValue: "MenuBar"), menu = Self(rawValue: "Menu"), toolbar = Self(rawValue: "Toolbar")
    public static let scrollArea = Self(rawValue: "ScrollArea"), scrollBar = Self(rawValue: "ScrollBar")
    public static let webArea = Self(rawValue: "WebArea"), splitter = Self(rawValue: "Splitter")
    // Containers, text and decoration.
    public static let group = Self(rawValue: "Group"), staticText = Self(rawValue: "StaticText"), image = Self(rawValue: "Image")
    public static let heading = Self(rawValue: "Heading"), listMarker = Self(rawValue: "ListMarker")
    public static let list = Self(rawValue: "List"), outline = Self(rawValue: "Outline"), table = Self(rawValue: "Table")
    public static let browser = Self(rawValue: "Browser"), tabGroup = Self(rawValue: "TabGroup")
    public static let radioGroup = Self(rawValue: "RadioGroup"), splitGroup = Self(rawValue: "SplitGroup")
    public static let layoutArea = Self(rawValue: "LayoutArea"), unknown = Self(rawValue: "Unknown")
}

/// A finer kind within a role: a dialog window, a secure text field, a window's close button…
public struct UISubrole: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let dialog = Self(rawValue: "Dialog"), systemDialog = Self(rawValue: "SystemDialog")
    public static let floatingWindow = Self(rawValue: "FloatingWindow"), sheet = Self(rawValue: "Sheet"), alert = Self(rawValue: "Alert")
    public static let closeButton = Self(rawValue: "CloseButton"), minimizeButton = Self(rawValue: "MinimizeButton")
    public static let zoomButton = Self(rawValue: "ZoomButton"), fullScreenButton = Self(rawValue: "FullScreenButton")
    public static let secureTextField = Self(rawValue: "SecureTextField")
}

/// What may be done to an element.
public struct UIAction: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    /// Press: what a click on the element does. XP-011: on an item of a list, tree, grid or tab strip, and on a radio
    /// button, it selects and does not open (macOS `AXPress` selects a file in Finder; UI Automation's Invoke opens
    /// it), so the same `dsctl pick` script does the same thing on both systems. A Windows transport tries
    /// SelectionItem first for those, otherwise Invoke, Toggle, SelectionItem, ExpandCollapse, and then a click in
    /// the middle of the element's frame.
    public static let press = Self(rawValue: "Press")
    public static let showMenu = Self(rawValue: "ShowMenu")
    public static let increment = Self(rawValue: "Increment"), decrement = Self(rawValue: "Decrement")
}

/// What may be read or set on an element.
public struct UIAttribute: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let role = Self(rawValue: "Role"), subrole = Self(rawValue: "Subrole")
    public static let position = Self(rawValue: "Position"), size = Self(rawValue: "Size")
    public static let children = Self(rawValue: "Children"), parent = Self(rawValue: "Parent")
    public static let title = Self(rawValue: "Title"), description = Self(rawValue: "Description"), help = Self(rawValue: "Help")
    public static let value = Self(rawValue: "Value"), placeholderValue = Self(rawValue: "PlaceholderValue")
    public static let enabled = Self(rawValue: "Enabled"), focused = Self(rawValue: "Focused"), selected = Self(rawValue: "Selected")
    public static let titleElement = Self(rawValue: "TitleUIElement"), selectedTextRange = Self(rawValue: "SelectedTextRange")
    public static let windows = Self(rawValue: "Windows"), focusedWindow = Self(rawValue: "FocusedWindow")
    public static let mainWindow = Self(rawValue: "MainWindow"), menuBar = Self(rawValue: "MenuBar")
    public static let focusedElement = Self(rawValue: "FocusedUIElement")
    public static let visibleRows = Self(rawValue: "VisibleRows"), visibleChildren = Self(rawValue: "VisibleChildren")
    public static let verticalScrollBar = Self(rawValue: "VerticalScrollBar"), horizontalScrollBar = Self(rawValue: "HorizontalScrollBar")
    /// Set on an application to ask a web engine (Chromium, Electron) to build its tree. A Windows transport warms the
    /// tree up instead (XP-011: no Document element yet → read again after 0.1 s, about 1 s at most).
    public static let enhancedUserInterface = Self(rawValue: "EnhancedUserInterface")
    public static let manualAccessibility = Self(rawValue: "ManualAccessibility")
}

/// A change in a program's tree the reader can be told about.
public struct UINotification: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let focusedElementChanged = Self(rawValue: "FocusedUIElementChanged")
    public static let created = Self(rawValue: "Created"), destroyed = Self(rawValue: "UIElementDestroyed")
    public static let menuOpened = Self(rawValue: "MenuOpened"), menuClosed = Self(rawValue: "MenuClosed")
    public static let windowCreated = Self(rawValue: "WindowCreated")
    public static let windowMoved = Self(rawValue: "WindowMoved"), windowResized = Self(rawValue: "WindowResized")
    public static let focusedWindowChanged = Self(rawValue: "FocusedWindowChanged"), mainWindowChanged = Self(rawValue: "MainWindowChanged")
    public static let layoutChanged = Self(rawValue: "LayoutChanged")
    public static let selectedChildrenChanged = Self(rawValue: "SelectedChildrenChanged")
    public static let selectedRowsChanged = Self(rawValue: "SelectedRowsChanged"), rowCountChanged = Self(rawValue: "RowCountChanged")
}

/// What one element says about itself, read in one round trip.
public struct UINodeInfo<Node> {
    public var role: UIRole?
    public var subrole: UISubrole?
    /// Global points, top-left origin.
    public var frame: CGRect?
    public var children: [Node] = []
    public var title: String?
    public var description: String?
    /// The value when it is text (a slider's number is not a name).
    public var value: String?
    /// The value when it is a number or a boolean (a checkbox or switch: 0 or 1).
    public var numericValue: Double? = nil
    public var placeholder: String? = nil
    public var help: String? = nil
    public var selected: Bool? = nil
    public var enabled: Bool?
    public var focused: Bool?
    public init(role: UIRole? = nil, subrole: UISubrole? = nil, frame: CGRect? = nil, children: [Node] = [], title: String? = nil,
                description: String? = nil, value: String? = nil, numericValue: Double? = nil, placeholder: String? = nil,
                help: String? = nil, selected: Bool? = nil, enabled: Bool? = nil, focused: Bool? = nil) {
        self.role = role; self.subrole = subrole; self.frame = frame; self.children = children; self.title = title
        self.description = description; self.value = value; self.numericValue = numericValue; self.placeholder = placeholder
        self.help = help; self.selected = selected; self.enabled = enabled; self.focused = focused
    }
}

public enum UITreeError: Error, Equatable {
    /// The program did not answer within the timeout.
    case timeout
    case failed
}

/// The narrow interface the reader goes through. Every call is made on the tree's own thread (macOS: `AXThread`;
/// Windows: a dedicated COM thread), never on the input (main) thread.
public protocol UITreeTransport: AnyObject {
    associatedtype Node: Hashable
    func application(_ process: ProcessID) -> Node
    /// How long one call waits for a program that does not answer, for every element. XP-011: on Windows this is the
    /// connection timeout (about 0.25 s); the transaction timeout does not bound a slow query, so a whole read is
    /// bounded by the caller (`AXSource.Timing`), not here.
    func setDefaultTimeout(_ seconds: Float)
    /// XP-011: a Windows transport reads the subtree in one cached request (`ElementFromHandleBuildCache` with
    /// `TreeScope_Subtree`, the control view, only what is on screen) and answers `info` from that cache.
    func info(_ node: Node) throws -> UINodeInfo<Node>
    func actions(_ node: Node) throws -> [UIAction]
    func isSettable(_ node: Node, _ attribute: UIAttribute) throws -> Bool
    func element(_ node: Node, _ attribute: UIAttribute) throws -> Node?
    func elements(_ node: Node, _ attribute: UIAttribute) throws -> [Node]
    /// A number or a boolean attribute (a scroll bar's value, whether an item is selected).
    func number(_ node: Node, _ attribute: UIAttribute) throws -> Double?
    /// The element with the keyboard focus anywhere on the system (where a context menu shows up when it is not
    /// under the program).
    func systemFocused() throws -> Node?
    @discardableResult func setBool(_ node: Node, _ attribute: UIAttribute, _ value: Bool) -> Bool
    @discardableResult func setString(_ node: Node, _ attribute: UIAttribute, _ value: String) -> Bool
    @discardableResult func perform(_ node: Node, _ action: UIAction) -> Bool
    /// Calls `handler` (on the tree's thread) when one of `notifications` is posted for `node` in `process`. The
    /// token stops it.
    func watch(process: ProcessID, node: Node, notifications: [UINotification], handler: @escaping (UINotification) -> Void) -> AnyObject?
    func unwatch(_ token: AnyObject)
    /// Whether `node` has a non-empty text selection, nil when it cannot say.
    func hasNonEmptySelection(_ node: Node) -> Bool?
    /// The deepest element at a global point, nil when nothing answers there. Throws when the call itself fails.
    func element(at point: CGPoint) throws -> Node?
    /// The process an element belongs to; nil when the system does not say.
    func process(of node: Node) -> ProcessID?
}

extension UITreeTransport {
    public func hasNonEmptySelection(_ node: Node) -> Bool? { nil }
    public func element(at point: CGPoint) throws -> Node? { throw UITreeError.failed }
    public func process(of node: Node) -> ProcessID? { nil }
    @discardableResult public func setString(_ node: Node, _ attribute: UIAttribute, _ value: String) -> Bool { false }
}
