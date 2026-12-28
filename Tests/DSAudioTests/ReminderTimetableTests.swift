import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import PAL
import XCTest
@testable import DSAudio
@testable import DSTesting

/// ST-09: the page's timetable (`ReminderPlan.upcoming`) promises exactly the slots the scheduler (`ReminderPlan.check`)
/// then meets — held side by side on fixed clocks: across midnight, the days the clocks change, other time zones, days
/// skipped, two alarms at one time, rules without a time, running timers and battery rules.
final class ReminderTimetableTests: XCTestCase {
    private func calendar(_ zone: String) -> Calendar {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: zone)!; return c
    }
    private func date(_ c: Calendar, _ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int = 0) -> Date {
        c.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
    }
    private func items(_ json: String) throws -> [ReminderItem] {
        try XCTUnwrap(Configuration.validated(Data((#"{"schemaVersion":1,"reminders":{"items":["# + json + "]}}").utf8)).reminders.items)
    }
    private func wall(_ c: Calendar, _ d: Date) -> String {
        // Not a DateFormatter: Foundation on Windows crashes in one that is given Asia/Kolkata.
        let at = c.dateComponents([.month, .day, .hour, .minute], from: d)
        func two(_ value: Int?) -> String { String(format: "%02d", value ?? -1) }
        return "\(two(at.month))-\(two(at.day)) \(two(at.hour)):\(two(at.minute))"
    }

    /// The scheduler run for a day and a minute, every 10 s; and what the timetable said at the start. `prepare` runs on
    /// the plan first (a timer started).
    private func compare(_ c: Calendar, from start: Date, _ list: [ReminderItem], prepare: (inout ReminderPlan) -> Void = { _ in },
                         file: StaticString = #filePath, line: UInt = #line) -> [String: [(at: Date, allowed: Bool)]] {
        var plan = ReminderPlan(); plan.calendar = c
        prepare(&plan)
        let end = start.addingTimeInterval(ReminderPlan.horizon)
        let promised = Dictionary(uniqueKeysWithValues: list.map { ($0.id, plan.upcoming($0, after: start, through: end)) })
        let next = Dictionary(uniqueKeysWithValues: list.map { ($0.id, plan.next($0, after: start)) })
        var met: [String: [(at: Date, allowed: Bool)]] = [:]
        _ = plan.check(list, at: start)          // what was already due at the start is not the timetable's
        var t = start.addingTimeInterval(10)
        while t <= end.addingTimeInterval(60) {
            for due in plan.check(list, at: t) where due.slot > start && due.slot <= end { met[due.id, default: []].append((at: due.slot, allowed: due.allowed)) }
            t += 10
        }
        for item in list {
            let p = promised[item.id] ?? [], m = met[item.id] ?? []
            XCTAssertEqual(p.map { wall(c, $0.at) }, m.map { wall(c, $0.at) }, "\(item.id): timetable vs scheduler", file: file, line: line)
            XCTAssertEqual(p.map(\.at), m.map(\.at), "\(item.id): to the second", file: file, line: line)
            XCTAssertEqual(p.map(\.allowed), m.map(\.allowed), "\(item.id): skipped or not", file: file, line: line)
            // The quick look the page already had (`next`) is the timetable's first.
            if let first = p.first { XCTAssertEqual(next[item.id] ?? nil, first.at, file: file, line: line) }
        }
        return promised
    }

    func testAcrossMidnight() throws {
        let c = calendar("Asia/Shanghai")
        let list = try items(#"{"id":"late","name":"睡觉","rule":{"at":["23:30","00:15","07:00"]}},{"id":"eyes","name":"远看","rule":{"every":45},"window":{"start":"20:00","end":"24:00"}}"#)
        let got = compare(c, from: date(c, 2026, 11, 23, 22), list)
        XCTAssertEqual(got["late"]!.map { wall(c, $0.at) }, ["11-23 23:30", "11-24 00:15", "11-24 07:00"])
        // 20:00 + 45 min steps: 20:45 … 23:15; 24:00 is not a step and the next day's 20:45 is the next.
        XCTAssertEqual(got["eyes"]!.map { wall(c, $0.at) }, ["11-23 22:15", "11-23 23:00", "11-23 23:45", "11-24 20:45", "11-24 21:30"])
    }

    /// A window that ends at 24:00 on a whole step: the midnight slot never rang, so it is not promised.
    func testTheWindowsEndAtMidnightIsNotPromised() throws {
        let c = calendar("Asia/Shanghai")
        let list = try items(#"{"id":"hourly","name":"整点","rule":{"every":60},"window":{"start":"20:00","end":"24:00"}}"#)
        let got = compare(c, from: date(c, 2026, 11, 23, 21, 30), list)
        XCTAssertEqual(got["hourly"]!.map { wall(c, $0.at) }, ["11-23 22:00", "11-23 23:00", "11-24 21:00"])
    }

    /// New York: 2026-03-08 has no 02:00–03:00; 2026-11-01 has 01:00–02:00 twice. An alarm at 10:00 rings at 10:00.
    func testTheDaysTheClocksChange() throws {
        let c = calendar("America/New_York")
        let list = try items(#"{"id":"ten","name":"十点","rule":{"at":["02:30","03:00","10:00"]}},{"id":"hour","name":"每小时","rule":{"every":60},"window":{"start":"00:00","end":"24:00"}}"#)
        let spring = compare(c, from: date(c, 2026, 3, 7, 12), list)
        XCTAssertEqual(spring["ten"]!.map { wall(c, $0.at) }, ["03-08 03:00", "03-08 10:00"], "02:30 does not exist: 03:00, once")
        XCTAssertEqual(ReminderItem.time(150, on: date(c, 2026, 3, 8, 12), c), date(c, 2026, 3, 8, 3))
        let fall = compare(c, from: date(c, 2026, 10, 31, 12), list)
        XCTAssertEqual(fall["ten"]!.map { wall(c, $0.at) }, ["11-01 02:30", "11-01 03:00", "11-01 10:00"])
        // The hourly one steps by real hours: 01:00 comes twice on the long day.
        XCTAssertEqual(fall["hour"]!.map { wall(c, $0.at) }.filter { $0 == "11-01 01:00" }.count, 2)
    }

    /// Lord Howe moves its clocks by half an hour; Kolkata is +05:30 with no change.
    func testOtherZones() throws {
        for (zone, y, mo, d) in [("Australia/Lord_Howe", 2026, 10, 3), ("Australia/Lord_Howe", 2026, 4, 4), ("Asia/Kolkata", 2026, 12, 20), ("Europe/London", 2026, 3, 28),
                                ("America/Santiago", 2026, 9, 5), ("America/Santiago", 2026, 4, 4)] {
            let c = calendar(zone)
            let list = try items(#"{"id":"a","name":"A","rule":{"at":["01:45","02:15","09:00"]}},{"id":"b","name":"B","rule":{"every":25},"window":{"start":"00:30","end":"03:30"}}"#)
            let got = compare(c, from: date(c, y, mo, d, 12), list)
            XCTAssertTrue(got["a"]!.contains { wall(c, $0.at).hasSuffix("09:00") }, zone)
            XCTAssertFalse(got["a"]!.isEmpty || got["b"]!.isEmpty, zone)
        }
    }

    func testDaysSkipped() throws {
        let c = calendar("Asia/Shanghai")
        // 2026-11-27 is a Friday: Saturday only.
        let list = try items(#"{"id":"sat","name":"周六","rule":{"at":["08:00"]},"days":[6]},{"id":"wk","name":"工作日","rule":{"every":120},"days":[1,2,3,4,5],"window":{"start":"09:00","end":"18:00"}}"#)
        let got = compare(c, from: date(c, 2026, 11, 27, 9, 30), list)
        XCTAssertEqual(got["sat"]!.map { wall(c, $0.at) }, ["11-28 08:00"])
        XCTAssertEqual(got["wk"]!.map { wall(c, $0.at) }, ["11-27 11:00", "11-27 13:00", "11-27 15:00", "11-27 17:00"], "nothing on Saturday")
    }

    func testTwoAtTheSameTime() throws {
        let c = calendar("Asia/Shanghai")
        let list = try items(#"{"id":"x","name":"甲","rule":{"at":["09:00"]}},{"id":"y","name":"乙","rule":{"every":60},"window":{"start":"08:00","end":"10:00"}}"#)
        let got = compare(c, from: date(c, 2026, 11, 23, 7), list)
        XCTAssertEqual(got["x"]!.map(\.at), [date(c, 2026, 11, 23, 9)])
        XCTAssertEqual(got["y"]!.map(\.at), [date(c, 2026, 11, 23, 9), date(c, 2026, 11, 23, 10)])
    }

    /// No time known: a battery rule, a timer not started, a paused one, an item switched off. Nothing is guessed.
    func testNoTimeNoSlot() throws {
        let c = calendar("Asia/Shanghai"), now = date(c, 2026, 11, 23, 10)
        let list = try items(#"{"id":"juice","name":"电量","rule":{"battery":20}},{"id":"tea","name":"泡茶","rule":{"after":5}},{"id":"off","name":"关","enabled":false,"rule":{"every":30}}"#)
        let got = compare(c, from: now, list)
        XCTAssertTrue(got.values.allSatisfy(\.isEmpty))
        var plan = ReminderPlan(); plan.calendar = c
        plan.timer(list[1], .start, at: now); plan.timer(list[1], .pause, at: now + 60)
        XCTAssertTrue(plan.upcoming(list[1], after: now + 60, through: now + 86400).isEmpty, "paused")
    }

    /// A running timer: once, or every step when it repeats; out of its window it still comes and is skipped.
    func testRunningTimers() throws {
        let c = calendar("Asia/Shanghai"), now = date(c, 2026, 11, 23, 16)
        let list = try items(#"{"id":"tea","name":"泡茶","rule":{"after":5}},{"id":"focus","name":"专注","rule":{"after":50,"repeat":true},"window":{"start":"09:00","end":"18:00"}}"#)
        let got = compare(c, from: now, list) { plan in
            plan.timer(list[0], .start, at: now); plan.timer(list[1], .start, at: now)
        }
        XCTAssertEqual(got["tea"]!.map(\.at), [now + 300])
        let focus = got["focus"]!
        XCTAssertEqual(focus.count, 28, "24 h / 50 min")
        XCTAssertEqual(focus.prefix(3).map(\.allowed), [true, true, false], "16:50, 17:40 in the window; 18:30 is not")
    }
}
