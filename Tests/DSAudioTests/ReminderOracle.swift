
// CFG-REMIND: the code that ran reminders before the list, kept only as the tests' reference (not shipped).
import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import PAL
import XCTest
@testable import DSAudio
@testable import DSTesting

/// TSK-REMIND-2's water and stand on the wall clock, moved here from the App: the reference the migration test holds
/// `ReminderPlan` to. Water and stand on the wall clock. Slots are the workday's start plus whole intervals, up to and including its end;
/// the start itself is not one. A slot is handled once, within a minute of its time: a Mac asleep through it skips it.
struct ReminderSchedule {
    /// The controller must have been used this long before a slot, or nobody is there.
    static let presence = 15 * 60.0
    /// A slot older than this when first seen (the Mac slept, the App started late) is not made up.
    static let late = 60.0
    /// Minutes after midnight (settings 「开工时间」「下班时间」, default 9:00–17:00).
    var workday = (start: 9 * 60, end: 17 * 60)
    var calendar = Calendar.current
    /// Items by id, in order: minutes between slots, 0 is off.
    private(set) var items: [(id: String, minutes: Double)] = []
    /// The last time the controller was used (`DesktopInput.Engine.isStrong`). The only trace of use kept.
    private(set) var lastUse: Date?
    private var handled: [String: Date] = [:]

    struct Due: Equatable { var id: String; var slot: Date; var present: Bool }

    mutating func configure(_ id: String, every minutes: Double) {
        let minutes = max(0, minutes)
        if let index = items.firstIndex(where: { $0.id == id }) { items[index].minutes = minutes } else { items.append((id, minutes)) }
    }
    mutating func use(at now: Date) { lastUse = now }

    /// The slots that just came, each once.
    mutating func check(at now: Date) -> [Due] {
        var due: [Due] = []
        for (id, minutes) in items {
            guard let slot = slot(every: minutes, atOrBefore: now), now.timeIntervalSince(slot) <= Self.late, handled[id] != slot else { continue }
            handled[id] = slot
            due.append(Due(id: id, slot: slot, present: lastUse.map { $0 >= slot.addingTimeInterval(-Self.presence) } ?? false))
        }
        return due
    }

    /// The latest slot at or before `now`, today.
    func slot(every minutes: Double, atOrBefore now: Date) -> Date? {
        guard minutes > 0, let (start, end) = day(of: now) else { return nil }
        let steps = (min(now, end).timeIntervalSince(start) / (minutes * 60)).rounded(.down)
        return steps >= 1 ? start.addingTimeInterval(steps * minutes * 60) : nil
    }
    /// The next slot after `now`, today or on a later day.
    func next(_ id: String, after now: Date) -> Date? {
        guard let minutes = items.first(where: { $0.id == id })?.minutes, minutes > 0 else { return nil }
        var day = now
        for _ in 0..<2 {
            guard let (start, end) = self.day(of: day) else { return nil }
            let steps = max(1, (now.timeIntervalSince(start) / (minutes * 60)).rounded(.down) + 1)
            let slot = start.addingTimeInterval(steps * minutes * 60)
            if slot <= end { return slot }
            guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: day)) else { return nil }
            day = tomorrow
        }
        return nil
    }
    private func day(of date: Date) -> (Date, Date)? {
        let midnight = calendar.startOfDay(for: date)
        guard let start = calendar.date(byAdding: .minute, value: workday.start, to: midnight),
              let end = calendar.date(byAdding: .minute, value: workday.end, to: midnight), end > start else { return nil }
        return (start, end)
    }
}

/// TSK-REMIND R3's low-battery tiers, moved here from the App (they are now two `battery` items): each tier speaks once
/// per discharge; a reading must hold `BatteryWatch.settle` seconds.
struct BatteryOracle {
    /// 0: nothing said yet; 1: 「电量低」 said; 2: 「电量很低」 said. Back to 0 on charging or ≥ `rearm`.
    private(set) var tier = 0
    private var reading: (level: Int, charging: Bool, since: Double)?

    /// From every decoded frame. Each tier speaks once per discharge.
    mutating func update(level: Int, charging: Bool, at now: Double) -> [ReminderKind] {
        if reading?.level != level || reading?.charging != charging { reading = (level, charging, now); return [] }
        guard let reading, now - reading.since >= BatteryWatch.settle else { return [] }
        if charging || level >= BatteryWatch.rearm { tier = 0; return [] }
        if level <= BatteryWatch.critical, tier < 2 { tier = 2; return [.batteryCritical] }
        if level <= BatteryWatch.low, tier < 1 { tier = 1; return [.batteryLow] }
        return []
    }
}

extension Reminders {
    func setSchedule(_ schedule: ReminderSchedule) { setCalendar(schedule.calendar) }
}
