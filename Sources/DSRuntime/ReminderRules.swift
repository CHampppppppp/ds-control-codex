// ReminderRules.swift — CFG-REMIND: when each reminder in the list is due.
//
// `ReminderPlan` is the scheduler: it walks the list, asks each item's rule for its latest slot (clock rules) or feeds it
// the settled battery reading (battery rules), and hands back what is due, once each. It never names a rule kind beyond
// those two families; a new kind is a case in `ReminderRule`, its entry in `ReminderRule.kinds` and its branches in
// DSConfig's `ReminderSchedule.swift` (AC-COVER B5: there, so `dsctl alarm` says the next time by the same rules).
// Fixed, not configurable: a slot missed by more than 60 s is not made up; a battery reading must hold 2 s.

import Foundation
import DSConfig

/// Runs the list: which items are due now, each slot once.
package struct ReminderPlan {
    /// A slot older than this when first seen (the Mac slept, the App started late) is not made up.
    package static let late = 60.0
    /// A battery reading must hold this long.
    package static let settle = BatteryWatch.settle
    package var calendar = Calendar.current
    /// The last time the controller was used (`DesktopInput.Engine.isStrong`). The only trace of use kept.
    package private(set) var lastUse: Date?
    private var handled: [String: Date] = [:]
    private var armed: [String: Bool] = [:]
    private var reading: (level: Int, charging: Bool, since: Double)?
    /// Timer items: running (a deadline) or paused (what was left). Not in the configuration.
    package struct Countdown: Equatable { package var deadline: Date?; package var remaining: Double }
    package private(set) var timers: [String: Countdown] = [:]
    package enum TimerAction: String { case start, pause, reset }

    package init() {}

    package struct Due: Equatable {
        package var id: String; package var slot: Date
        /// The controller was used in the item's presence window (always, when it does not ask).
        package var present: Bool
        /// On the item's days and inside its window (a timer can run out at any time).
        package var allowed = true
    }

    package mutating func use(at now: Date) { lastUse = now }

    /// The clock items that just came due, each once.
    package mutating func check(_ items: [ReminderItem], at now: Date) -> [Due] {
        var due: [Due] = []
        for item in items where item.enabled && !item.rule.isBattery {
            guard let slot = item.rule.slot(item, atOrBefore: now, calendar, deadline: timers[item.id]?.deadline), handled[item.id] != slot else { continue }
            handled[item.id] = slot
            if case .after(let minutes, let repeats) = item.rule { advance(item.id, minutes: minutes, repeats: repeats, after: now) }
            guard now.timeIntervalSince(slot) <= Self.late else { continue }
            let present = item.presenceMinutes == 0 || lastUse.map { $0 >= slot.addingTimeInterval(-Double(item.presenceMinutes) * 60) } ?? false
            due.append(Due(id: item.id, slot: slot, present: present, allowed: item.allows(slot, calendar)))
        }
        return due
    }

    /// From every decoded frame: the battery items that just crossed their level. Each speaks once per discharge and
    /// is armed again on charging or at its `rearm`; when several are crossed at once only the lowest speaks (as
    /// TSK-REMIND did: straight down to 10 % says only 「电量很低」), and all of them count as said.
    package mutating func battery(_ items: [ReminderItem], level: Int, charging: Bool, at now: Double, date: Date) -> [String] {
        if reading?.level != level || reading?.charging != charging { reading = (level, charging, now); return [] }
        guard let reading, now - reading.since >= Self.settle else { return [] }
        var crossed: [(id: String, percent: Int)] = []
        for item in items where item.enabled {
            guard case .battery(let percent, let rearm) = item.rule else { continue }
            if charging || level >= rearm { armed[item.id] = true; continue }
            if level <= percent, armed[item.id] ?? true {
                armed[item.id] = false
                if item.allows(date, calendar) { crossed.append((item.id, percent)) }
            }
        }
        return crossed.min { $0.percent < $1.percent }.map { [$0.id] } ?? []
    }

    package func next(_ item: ReminderItem, after now: Date) -> Date? {
        item.enabled ? item.rule.next(item, after: now, calendar, deadline: timers[item.id]?.deadline) : nil
    }

    /// ST-09: how far the page's timetable looks ahead.
    package static let horizon = 24 * 3600.0
    /// ST-09: the slots `check` will meet after `now`, through `end` (`ReminderRule.upcoming`); none for an item switched off.
    package func upcoming(_ item: ReminderItem, after now: Date, through end: Date) -> [(at: Date, allowed: Bool)] {
        item.enabled ? item.rule.upcoming(item, after: now, through: end, calendar, deadline: timers[item.id]?.deadline) : []
    }

    package mutating func timer(_ item: ReminderItem, _ action: TimerAction, at now: Date) {
        guard case .after(let minutes, _) = item.rule else { return }
        let full = Double(minutes) * 60
        switch action {
        case .start:
            let left = timers[item.id].map { $0.deadline.map { $0.timeIntervalSince(now) } ?? $0.remaining } ?? full
            timers[item.id] = Countdown(deadline: now.addingTimeInterval(max(0, left)), remaining: left)
        case .pause:
            guard let deadline = timers[item.id]?.deadline else { return }
            timers[item.id] = Countdown(deadline: nil, remaining: max(0, deadline.timeIntervalSince(now)))
        case .reset:
            timers[item.id] = nil
        }
    }

    private mutating func advance(_ id: String, minutes: Int, repeats: Bool, after now: Date) {
        guard repeats, var deadline = timers[id]?.deadline else { timers[id] = nil; return }
        let step = Double(minutes) * 60
        while deadline <= now { deadline.addTimeInterval(step) }
        timers[id] = Countdown(deadline: deadline, remaining: step)
    }
}
