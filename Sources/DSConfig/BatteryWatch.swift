import Foundation

// AC-CORE: moved from Reminders.swift (the light and reminder defaults are made from these numbers).
/// The built-in battery tiers in percent (TSK-REMIND R3), the level that re-arms them, and how long a reading must hold.
/// They seed the two `battery` items of the old settings (`ReminderItem.legacy`).
package enum BatteryWatch {
    package static let low = 20, critical = 10, rearm = 30, settle = 2.0
}
