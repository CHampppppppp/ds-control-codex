// What a link is called where the user reads it (menu, status lines). The words are the dictionary's (XP-107: moved
// here from the App's ControllerTransport.swift, because the link type itself is now PAL's and knows no words).
import PAL
import DSConfig

extension HIDLink {
    package var label: String {
        switch self {
        case .usb: "USB"
        case .bluetooth: L10n.t("app.controllerTransport.bluetooth.name")
        case .remote: L10n.t("app.controllerTransport.remote.name")
        }
    }
}
