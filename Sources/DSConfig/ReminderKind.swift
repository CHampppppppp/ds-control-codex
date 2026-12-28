import Foundation

// AC-CORE: moved from Reminders.swift (the shipped reminder items are built from these); `reminder` stays in the App.
/// The built-in reminders.
package enum ReminderKind: String, CaseIterable {
    case batteryCritical = "battery-critical", batteryLow = "battery-low", stand, water
    package var label: String {
        switch self {
        case .batteryCritical: return L10n.t("app.reminders.kind.batteryCritical.name")
        case .batteryLow: return L10n.t("app.reminders.kind.batteryLow.name")
        case .stand: return L10n.t("app.reminders.kind.stand.name")
        case .water: return L10n.t("app.reminders.kind.water.name")
        }
    }
}
