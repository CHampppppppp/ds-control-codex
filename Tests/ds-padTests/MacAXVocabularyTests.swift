import XCTest
import PAL
import PlatformMac

/// XP-113: PAL's neutral interface-tree vocabulary against the AX names, both ways. WRITTEN ON WINDOWS AND NEVER
/// COMPILED ON A MAC.
final class MacAXVocabularyTests: XCTestCase {
    func testEveryNeutralNameMapsToItsAXNameAndBack() {
        for role in MacAXVocabulary.roles { XCTAssertEqual(MacAXVocabulary.role(MacAXVocabulary.ax(role)), role) }
        for subrole in MacAXVocabulary.subroles { XCTAssertEqual(MacAXVocabulary.subrole(MacAXVocabulary.ax(subrole)), subrole) }
        for action in MacAXVocabulary.actions { XCTAssertEqual(MacAXVocabulary.action(MacAXVocabulary.ax(action)), action) }
        for attribute in MacAXVocabulary.attributes { XCTAssertEqual(MacAXVocabulary.attribute(MacAXVocabulary.ax(attribute)), attribute) }
        for name in MacAXVocabulary.notifications { XCTAssertEqual(MacAXVocabulary.notification(MacAXVocabulary.ax(name)), name) }
    }

    /// The AX constants the system defines, spelled as the SDK spells them.
    func testTheAXNamesAreTheSystemsConstants() {
        XCTAssertEqual(MacAXVocabulary.ax(UIRole.button), "AXButton")
        XCTAssertEqual(MacAXVocabulary.ax(UIRole.staticText), "AXStaticText")
        XCTAssertEqual(MacAXVocabulary.ax(UISubrole.secureTextField), "AXSecureTextField")
        XCTAssertEqual(MacAXVocabulary.ax(UIAction.press), "AXPress")
        XCTAssertEqual(MacAXVocabulary.ax(UIAttribute.titleElement), "AXTitleUIElement")
        XCTAssertEqual(MacAXVocabulary.ax(UIAttribute.focusedElement), "AXFocusedUIElement")
        XCTAssertEqual(MacAXVocabulary.ax(UINotification.destroyed), "AXUIElementDestroyed")
        XCTAssertEqual(MacAXVocabulary.ax(UINotification.focusedElementChanged), "AXFocusedUIElementChanged")
    }

    /// A role an app makes up still reads as itself, without the prefix, as it did before.
    func testAnUnknownAXNameKeepsItsName() {
        XCTAssertEqual(MacAXVocabulary.role("AXRuler").rawValue, "Ruler")
        XCTAssertEqual(MacAXVocabulary.role("Custom").rawValue, "Custom")
    }
}
