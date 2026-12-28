import Foundation

// CFG-REMIND: when each reminder in the list is due, on the clock. Moved from ds-pad's `ReminderRules.swift`
// (AC-COVER B5) so `dsctl alarm` says when an alarm rings next with the App's own rules; the scheduler
// (`ReminderPlan`) stays in the App. A timer item (`after`) is due at its deadline, which only the App knows.

extension ReminderItem {
    /// ISO weekday (1 = Monday) of a date.
    package static func weekday(_ date: Date, _ calendar: Calendar) -> Int { (calendar.component(.weekday, from: date) + 5) % 7 + 1 }
    /// On one of its days and inside its window.
    package func allows(_ date: Date, _ calendar: Calendar) -> Bool {
        guard days.contains(Self.weekday(date, calendar)) else { return false }
        let minute = Double(calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date))
            + Double(calendar.component(.second, from: date)) / 60
        return minute >= Double(window.start) && minute <= Double(window.end)
    }
    /// ST-09: minutes after midnight as that day's wall-clock time (24:00 is the next midnight). Adding the minutes to
    /// midnight, as before, counted an hour wrong on a day the clocks change (an alarm at 10:00 rang at 11:00 on the
    /// spring-forward day). A time the clocks skip is the moment they jump (02:30 → 03:00); a time they repeat is the
    /// first of the two. Not `Calendar.date(bySettingHour:)`: on Lord Howe's half-hour change it gives the next day.
    package static func time(_ minutes: Int, on day: Date, _ calendar: Calendar) -> Date? {
        let midnight = calendar.startOfDay(for: day)
        if minutes >= 24 * 60 { return calendar.date(byAdding: .day, value: 1, to: midnight).map(calendar.startOfDay(for:)) }
        let zone = calendar.timeZone, first = calendar.dateComponents([.hour, .minute], from: midnight)
        // A day whose midnight the clocks skip starts later (00:00 → 01:00): what comes before is that start.
        let start = (first.hour ?? 0) * 60 + (first.minute ?? 0)
        if minutes <= start { return midnight }
        let base = Double(zone.secondsFromGMT(for: midnight)), wall = Double(minutes - start) * 60
        var at = midnight.addingTimeInterval(wall)
        for _ in 0..<2 {
            at = midnight.addingTimeInterval(wall + base - Double(zone.secondsFromGMT(for: at)))
            let c = calendar.dateComponents([.hour, .minute], from: at)
            if c.hour == minutes / 60, c.minute == minutes % 60, calendar.isDate(at, inSameDayAs: midnight) { return at }
        }
        guard let jump = zone.nextDaylightSavingTimeTransition(after: midnight), calendar.isDate(jump, inSameDayAs: midnight) else { return nil }
        return jump
    }
    /// The day's window as dates, when the item runs that day.
    package func window(on date: Date, _ calendar: Calendar) -> (Date, Date)? {
        guard days.contains(Self.weekday(date, calendar)) else { return nil }
        guard let start = Self.time(window.start, on: date, calendar),
              let end = Self.time(window.end, on: date, calendar), end > start else { return nil }
        return (start, end)
    }
}

extension ReminderRule {
    /// Battery rules are fed readings; the others run on the clock.
    package var isBattery: Bool { if case .battery = self { return true }; return false }

    /// The latest slot at or before `now` (clock rules), today; a timer's slot is its deadline.
    package func slot(_ item: ReminderItem, atOrBefore now: Date, _ calendar: Calendar, deadline: Date?) -> Date? {
        switch self {
        case .every(let minutes):
            guard let (start, end) = item.window(on: now, calendar) else { return nil }
            let step = Double(minutes) * 60
            let steps = (min(now, end).timeIntervalSince(start) / step).rounded(.down)
            return steps >= 1 ? start.addingTimeInterval(steps * step) : nil
        case .at(let times):
            guard item.days.contains(ReminderItem.weekday(now, calendar)) else { return nil }
            return times.filter { $0 >= item.window.start && $0 <= item.window.end }
                .compactMap { ReminderItem.time($0, on: now, calendar) }.filter { $0 <= now }.last
        case .after:
            guard let deadline, deadline <= now else { return nil }
            return deadline
        case .battery:
            return nil
        }
    }

    /// The next slot after `now`, within a week; nil for battery rules and stopped timers.
    package func next(_ item: ReminderItem, after now: Date, _ calendar: Calendar, deadline: Date?) -> Date? {
        switch self {
        case .every(let minutes):
            let step = Double(minutes) * 60
            var day = now
            for _ in 0..<8 {
                if let (start, end) = item.window(on: day, calendar) {
                    let steps = max(1, (now.timeIntervalSince(start) / step).rounded(.down) + 1)
                    let slot = start.addingTimeInterval(steps * step)
                    // ST-09: a slot at the window's end of 24:00 is the next midnight, where the scheduler already looks
                    // at the next day's window: it never rang, so it is not promised.
                    if slot <= end, calendar.isDate(slot, inSameDayAs: start) { return slot }
                }
                guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: day)) else { return nil }
                day = tomorrow
            }
            return nil
        case .at(let times):
            var day = calendar.startOfDay(for: now)
            for _ in 0..<8 {
                if item.days.contains(ReminderItem.weekday(day, calendar)),
                   let slot = times.filter({ $0 >= item.window.start && $0 <= item.window.end })
                       .compactMap({ ReminderItem.time($0, on: day, calendar) }).first(where: { $0 > now }) {
                    return slot
                }
                guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: day) else { return nil }
                day = tomorrow
            }
            return nil
        case .after:
            return deadline
        case .battery:
            return nil
        }
    }

    /// ST-09: every slot after `now` up to and including `end`, as the scheduler will meet them: clock rules by walking
    /// `next`, a running timer from its deadline (and on, a step at a time, when it repeats). A battery rule, a stopped
    /// timer: none (when the time is unknown nothing is guessed). `allowed` false: the slot comes, but outside the item's
    /// days or window, so it is skipped (only a timer can do that). Whether someone is there is not known in advance.
    package func upcoming(_ item: ReminderItem, after now: Date, through end: Date, _ calendar: Calendar, deadline: Date?) -> [(at: Date, allowed: Bool)] {
        var slots: [Date] = []
        switch self {
        case .every, .at:
            var from = now
            // At most one a minute: a day of slots is 1441 at most.
            while slots.count <= 24 * 60 + 1, let slot = next(item, after: from, calendar, deadline: nil), slot <= end {
                if slot > from { slots.append(slot) }
                from = slot
            }
        case .after(let minutes, let repeats):
            guard var slot = deadline else { break }
            let step = Double(max(1, minutes)) * 60
            while slot <= end {
                if slot > now { slots.append(slot) }
                guard repeats else { break }
                slot.addTimeInterval(step)
            }
        case .battery:
            break
        }
        return slots.map { ($0, item.allows($0, calendar)) }
    }
}
