import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import PAL
import XCTest
@testable import DSAudio
@testable import DSTesting

/// CFG-REMIND: the reminder list — migration from the four built-in reminders, the four rules, days and windows, checks.
final class ReminderListTests: XCTestCase {
    private var calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Shanghai")!; return c }()
    /// 2026-11-23 (a Monday) plus `day` days, at hh:mm:ss, Shanghai.
    private func at(_ h: Int, _ m: Int, _ s: Int = 0, day: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: 23 + day, hour: h, minute: m, second: s))!
    }
    private func validated(_ body: String) throws -> Configuration {
        try Configuration.validated(Data(("{\"schemaVersion\":1," + body + "}").utf8))
    }
    private func item(_ json: String) throws -> ReminderItem {
        try XCTUnwrap(validated(#""reminders":{"items":["# + json + "]}").reminders.items?.first)
    }

    // MARK: Migration

    /// 不得违背 2: an old file's four reminders fire exactly when TSK-REMIND-2's code fired them. Both run side by side
    /// for two days, every 10 s, with the same use and battery traces: Monday and Sunday, through midnight, the battery
    /// from 35 % down to 5 %, charged, and down again.
    func testOldSettingsBecomeFourItemsThatFireAtTheSameTimes() throws {
        for (stand, water, workday) in [(30.0, 60.0, (540, 1020)), (45, 0, (510, 1110)), (120, 90, (360, 900))] {
            var old = ReminderSchedule(); old.calendar = calendar; old.workday = workday
            old.configure("stand", every: stand); old.configure("water", every: water)
            var watch = BatteryOracle()
            var plan = ReminderPlan(); plan.calendar = calendar
            let items = ReminderItem.legacy(stand: stand, water: water, workday: workday)
            XCTAssertEqual(items.map(\.id), ["stand", "water", "battery-low", "battery-critical"])
            var before: [String] = [], after: [String] = []
            var t = at(0, 0), seconds = 0.0
            while t <= at(23, 59, day: 6) {
                let minute = Int(t.timeIntervalSince(at(0, 0)) / 60)
                if minute % 37 < 20 { old.use(at: t); plan.use(at: t) }       // in use for 20 minutes out of every 37
                before += old.check(at: t).map { "\($0.id) \($0.slot) \($0.present)" }
                after += plan.check(items, at: t).map { "\($0.id) \($0.slot) \($0.present)" }
                let level = [35, 30, 22, 19, 15, 11, 9, 5, 5, 40, 80, 25, 8][min(12, minute / 400)]
                let charging = minute / 400 == 9
                before += watch.update(level: level, charging: charging, at: seconds).map(\.rawValue)
                after += plan.battery(items, level: level, charging: charging, at: seconds, date: t)
                t += 10; seconds += 10
            }
            XCTAssertFalse(before.isEmpty)
            XCTAssertEqual(after, before, "stand \(stand) water \(water) workday \(workday)")
        }
    }

    /// A user who never edits the list writes nothing new; the effective list is the four, from the parameters.
    func testTheDefaultWritesNothingNewAndRunsTheFour() throws {
        let shipped = Configuration.builtIn
        XCTAssertNil(shipped.reminders.items)
        let written = try XCTUnwrap(JSONSerialization.jsonObject(with: shipped.encoded(differencesOnly: true)) as? [String: Any])
        XCTAssertNil(written["reminders"])
        XCTAssertEqual(shipped.reminderItems, ReminderItem.legacy(stand: 30, water: 60, workday: (540, 1020)))
        let set = try validated(#""parameters":{"standReminderMinutes":45,"workdayStart":510}"#)
        XCTAssertEqual(set.reminderItems[0].rule, .every(minutes: 45)); XCTAssertEqual(set.reminderItems[0].window.start, 510)
        let water = set.reminderItems[1]
        XCTAssertEqual(water.voices, [AlarmVoice(path: "builtin:water")]); XCTAssertEqual(water.cue, "reminder-water"); XCTAssertEqual(water.presenceMinutes, 15)
        XCTAssertEqual(set.reminderItems[3].priority, 9); XCTAssertEqual(set.reminderItems[3].rule, .battery(percent: 10, rearm: 30))
    }

    /// Written once, read back the same (the page writes whole items).
    func testItemsRoundTrip() throws {
        let config = try validated(#""reminders":{"gapSeconds":5,"items":[{"id":"lunch","name":"吃饭","rule":{"at":["12:00","11:30"]},"days":[1,2,3,4,5],"window":{"start":"08:00","end":"24:00"},"cue":"reminder-water","voice":"builtin:water","volume":60,"priority":3,"light":"agent-done"},{"id":"focus","name":"专注","rule":{"after":25,"repeat":true}},{"id":"juice","name":"快没电","rule":{"battery":30}}]}"#)
        let items = try XCTUnwrap(config.reminders.items)
        XCTAssertEqual(items[0].rule, .at([690, 720])); XCTAssertEqual(items[0].window.end, 1440); XCTAssertEqual(items[0].light, "agent-done")
        XCTAssertEqual(items[1].cue, ReminderItem.defaultCue); XCTAssertEqual(items[1].voices, []); XCTAssertEqual(items[1].days, ReminderItem.allDays)
        XCTAssertEqual(items[2].rule, .battery(percent: 30, rearm: 40))
        let again = try Configuration.validated(config.encoded(differencesOnly: true))
        XCTAssertEqual(again.reminders, config.reminders)
    }

    // MARK: Rules

    func testEveryRunsInsideItsOwnWindowAndDays() throws {
        var plan = ReminderPlan(); plan.calendar = calendar
        let item = try item(#"{"id":"eyes","name":"看远处","rule":{"every":20},"days":[6,7],"window":{"start":"10:00","end":"11:00"}}"#)
        func run(day: Int) -> [Date] {
            var seen: [Date] = [], t = at(0, 0, day: day)
            while t < at(23, 59, day: day) { seen += plan.check([item], at: t).map(\.slot); t += 10 }
            return seen
        }
        XCTAssertEqual(run(day: 0), [], "Monday is not one of its days")
        XCTAssertEqual(run(day: 5), [at(10, 20, day: 5), at(10, 40, day: 5), at(11, 0, day: 5)], "Saturday")
        XCTAssertEqual(plan.next(item, after: at(12, 0)), at(10, 20, day: 5), "from Monday: Saturday's first")
    }

    func testAtFiresEachTimeOnceInsideTheWindow() throws {
        var plan = ReminderPlan(); plan.calendar = calendar
        let item = try item(#"{"id":"pills","name":"吃药","rule":{"at":["08:00","13:00","22:30"]},"window":{"start":"07:00","end":"22:00"}}"#)
        var seen: [Date] = [], t = at(0, 0)
        while t < at(23, 59) { seen += plan.check([item], at: t).map(\.slot); t += 10 }
        XCTAssertEqual(seen, [at(8, 0), at(13, 0)], "22:30 is outside the window")
        XCTAssertEqual(plan.next(item, after: at(13, 0)), at(8, 0, day: 1))
        var late = ReminderPlan(); late.calendar = calendar
        XCTAssertEqual(late.check([item], at: at(8, 1, 1)), [], "missed by more than a minute: not made up")
    }

    func testAfterIsATimerStartedPausedAndResetFromThePage() throws {
        var plan = ReminderPlan(); plan.calendar = calendar
        let once = try item(#"{"id":"tea","name":"泡茶","rule":{"after":5}}"#)
        let loop = try item(#"{"id":"focus","name":"专注","rule":{"after":25,"repeat":true}}"#)
        XCTAssertEqual(plan.check([once, loop], at: at(10, 0)), [], "not started")
        plan.timer(once, .start, at: at(10, 0)); plan.timer(loop, .start, at: at(10, 0))
        plan.timer(once, .pause, at: at(10, 2))
        XCTAssertEqual(plan.timers["tea"]?.remaining, 180)
        XCTAssertEqual(plan.check([once, loop], at: at(10, 5)), [])
        plan.timer(once, .start, at: at(10, 10))
        XCTAssertEqual(plan.check([once, loop], at: at(10, 13)).map(\.id), ["tea"])
        XCTAssertNil(plan.timers["tea"], "a timer without repeat stops")
        XCTAssertEqual(plan.check([once, loop], at: at(10, 25)).map(\.id), ["focus"])
        XCTAssertEqual(plan.next(loop, after: at(10, 25)), at(10, 50), "repeats")
        plan.timer(loop, .reset, at: at(10, 30)); XCTAssertNil(plan.next(loop, after: at(10, 30)))
    }

    /// A timer that runs out outside its days or window is skipped and says why.
    func testATimerOutsideItsWindowIsSkipped() throws {
        let reminders = Reminders(service: ReminderService())
        var now = at(21, 0), cues: [String] = []
        reminders.service.log = { _ in }; reminders.service.port = .init(cue: { cues.append($0.id); return 0 }, voice: { _ in 0 }, stop: {})
        reminders.now = { now }; reminders.away = { false }
        reminders.configured = { [try! self.item(#"{"id":"tea","name":"泡茶","rule":{"after":5},"window":{"start":"09:00","end":"21:02"}}"#)] }
        reminders.setSchedule({ var s = ReminderSchedule(); s.calendar = calendar; return s }())
        reminders.reading(level: 80, charging: false, at: 0)
        reminders.tick(at: 0, stand: 0, water: 0)
        XCTAssertTrue(reminders.timer("tea", .start))
        now = at(21, 5); reminders.tick(at: 1, stand: 0, water: 0)
        XCTAssertEqual(reminders.outcomes["tea"]?.skipped, "不在生效的星期或时段"); XCTAssertEqual(cues, [])
        XCTAssertFalse(reminders.timer("nope", .start))
    }

    func testBatteryItemsUseTheirOwnLevelsAndOnlyTheLowestSpeaksWhenSeveralAreCrossed() throws {
        var plan = ReminderPlan(); plan.calendar = calendar
        let items = [try item(#"{"id":"half","name":"一半","rule":{"battery":50,"rearm":60}}"#),
                     try item(#"{"id":"low","name":"低","rule":{"battery":25,"rearm":60}}"#)]
        var said: [String] = [], t = 0.0
        for (level, charging) in [(70, false), (45, false), (20, false), (55, false), (45, false), (61, false), (10, false), (10, true), (40, false)] {
            said += plan.battery(items, level: level, charging: charging, at: t, date: at(12, 0))
            said += plan.battery(items, level: level, charging: charging, at: t + 2, date: at(12, 0))
            t += 10
        }
        XCTAssertEqual(said, ["half", "low", "low", "half"],
                       "45: half; 20: low; 55 is not 60 so half stays said; 61 re-arms both; 10 crosses both: only low; charging re-arms")
    }

    func testPresenceIsPerItemAndZeroDoesNotAsk() throws {
        var plan = ReminderPlan(); plan.calendar = calendar
        let ask = try item(#"{"id":"a","name":"a","rule":{"every":30},"presenceMinutes":5}"#)
        let never = try item(#"{"id":"b","name":"b","rule":{"every":30}}"#)
        plan.use(at: at(9, 54))
        XCTAssertEqual(plan.check([ask, never], at: at(10, 0)).map(\.present), [false, true])
        plan.use(at: at(10, 25))
        XCTAssertEqual(plan.check([ask, never], at: at(10, 30)).map(\.present), [true, true])
    }

    // MARK: Checks

    func testWrongItemsRejectTheWholeFile() throws {
        let bad: [(String, String)] = [
            (#"{"id":"a","name":"a","rule":{"every":30},"cue":"no-such-cue"}"#, "cue"),
            (#"{"id":"a","name":"a","rule":{"every":30},"light":"disco"}"#, "light"),
            (#"{"id":"a","name":"a","rule":{"every":30},"voice":"assets/voice/none.wav"}"#, "voice"),
            (#"{"id":"a","name":"a","rule":{"every":30},"voice":"builtin:lunch"}"#, "voice"),
            (#"{"id":"a","name":"a","rule":{"every":30},"voice":"/etc/passwd"}"#, "voice"),
            (#"{"id":"a","name":"a","rule":{"every":30,"at":["10:00"]}}"#, "rule"),
            (#"{"id":"a","name":"a","rule":{"every":0}}"#, "rule.every"),
            (#"{"id":"a","name":"a","rule":{"battery":30,"rearm":20}}"#, "rule.rearm"),
            (#"{"id":"a","name":"a","rule":{"at":["25:00"]}}"#, "rule.at[0]"),
            (#"{"id":"a","name":"a","rule":{"every":30},"window":{"start":"12:00","end":"11:00"}}"#, "window.end"),
            (#"{"id":"a","name":"a","rule":{"every":30},"days":[0]}"#, "days[0]"),
            (#"{"id":"a","name":"a","rule":{"every":30},"volume":101}"#, "volume"),
            (#"{"id":"A b","name":"a","rule":{"every":30}}"#, "id"),
            (#"{"id":"a","name":"a","rule":{"every":30},"script":"rm"}"#, "script"),
        ]
        for (json, field) in bad {
            XCTAssertThrowsError(try validated(#""reminders":{"items":["# + json + "]}"), json) { error in
                XCTAssertEqual((error as? Configuration.Invalid)?.field, "reminders.items[0]." + field, json)
            }
        }
        XCTAssertThrowsError(try validated(#""reminders":{"items":[{"id":"a","name":"a","rule":{"every":30}},{"id":"a","name":"b","rule":{"every":30}}]}"#))
        XCTAssertThrowsError(try validated(#""reminders":{"gapSeconds":61}"#))
    }

    /// 不得违背 5: a bound voice is checked natively — 20 s is fine, 20.1 s rejects the file.
    func testAnAssetVoiceMustBeAtMostTwentySeconds() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("reminder-assets-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("assets/voice"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let saved = Assets.shared; Assets.shared = Assets(root: root); defer { Assets.shared = saved }
        for (name, seconds) in [("ok", 20.0), ("long", 20.1)] {
            try WorkshopAudio.wav(WorkshopAudio.silence(seconds)).write(to: root.appendingPathComponent("assets/voice/\(name).wav"))
        }
        XCTAssertEqual(try item(#"{"id":"a","name":"a","rule":{"every":30},"voice":"assets/voice/ok.wav"}"#).voices.map(\.path), ["assets/voice/ok.wav"])
        XCTAssertThrowsError(try validated(#""reminders":{"items":[{"id":"a","name":"a","rule":{"every":30},"voice":"assets/voice/long.wav"}]}"#))
    }

    // MARK: Playing

    /// Each item opens with its own cue: the built-in four through their events, a user's item with the cue it names.
    func testEachItemPlaysItsOwnCueAndVoice() throws {
        var events: [String] = []
        let haptics = HapticEvents()
        haptics.enabled = { true }; haptics.forwarding = { false }; haptics.log = { _ in }
        haptics.playCoils = { left, _ in events.append("\(left.count)"); return true }
        XCTAssertNotNil(haptics.reminderCue(Reminder(id: "water", label: "喝水", cue: "reminder-water", voice: "")))
        XCTAssertNotNil(haptics.reminderCue(Reminder(id: "lunch", label: "吃饭", cue: ReminderItem.defaultCue, voice: "")))
        XCTAssertNil(haptics.reminderCue(Reminder(id: "x", label: "x", cue: "nope", voice: "")))
        XCTAssertEqual(events.count, 2)
        XCTAssertNotEqual(events[0], events[1], "reminder-custom is told apart from water")
        XCTAssertEqual(Names.table.events[ReminderItem.defaultCue]?.cue, ReminderItem.defaultCue)
    }

    func testPriorityThenListOrderAndTheConfiguredPauses() throws {
        let service = ReminderService(), reminders = Reminders(service: service)
        var log: [String] = [], now = at(9, 59, 55)
        service.log = { _ in }
        service.port = .init(cue: { log.append("cue \($0.id) \($0.cue)"); return 0.1 }, voice: { log.append("voice \($0.voice) \($0.volume)"); return 1 }, stop: {})
        reminders.now = { now }; reminders.away = { false }; reminders.setSchedule({ var s = ReminderSchedule(); s.calendar = calendar; return s }())
        let config = try validated(#""reminders":{"gapSeconds":10,"leadSeconds":0.5,"items":[{"id":"a","name":"a","rule":{"every":60},"voice":"builtin:water","volume":50},{"id":"b","name":"b","rule":{"every":60},"priority":2},{"id":"c","name":"c","rule":{"every":60}}]}"#)
        reminders.configured = { config.reminders.items }; reminders.settings = { config.reminders }
        reminders.reading(level: 80, charging: false, at: 0)
        reminders.tick(at: 0, stand: 30, water: 60)
        now = at(10, 0); reminders.tick(at: 5, stand: 30, water: 60)
        XCTAssertEqual(log, ["cue b reminder-custom"])
        XCTAssertEqual(service.waiting.map(\.id), ["a", "c"])
        reminders.tick(at: 5.6); reminders.tick(at: 6.6); reminders.tick(at: 16.5)
        XCTAssertEqual(log.count, 2, "10 s between two reminders")
        reminders.tick(at: 16.6)
        XCTAssertEqual(log.last, "cue a reminder-custom")
        reminders.tick(at: 17.25)
        XCTAssertEqual(log.last, "voice builtin:water 0.5")
        let status = reminders.status
        XCTAssertEqual((status["items"] as? [[String: Any]])?.map { $0["id"] as? String }, ["a", "b", "c"])
        XCTAssertEqual(status["edited"] as? Bool, true)
    }

    func testAnAssetVoicePlaysAtTheItemsVolumeAndNeverAboveOne() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("reminder-speaker-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("assets/voice"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try WorkshopAudio.wav([Float](repeating: 0.5, count: 480)).write(to: root.appendingPathComponent("assets/voice/hi.wav"))
        var played: [[Float]] = []
        let speaker = ReminderSpeaker(port: .init(transport: { .bluetooth }, forwarding: { false }, usbPlay: { _ in true }, usbStop: {},
            route: { _ in }, bluetoothPlay: { played.append($0); return true }, bluetoothStop: {}, after: { _, _ in }, volume: { 1 }),
            library: .init(clips: ["water": [2, -2]]))
        speaker.assets = { Assets(root: root) }
        XCTAssertEqual(speaker.play(Reminder(id: "a", label: "a", cue: "", voice: "assets/voice/hi.wav", volume: 0.5)), 0.01, accuracy: 0.0001)
        XCTAssertEqual(Double(played[0][100]), 0.25, accuracy: 0.001)
        _ = speaker.play(Reminder(id: "b", label: "b", cue: "", voice: "builtin:water"))
        XCTAssertEqual(played[1], [1, -1], "clamped")
        XCTAssertEqual(speaker.play(Reminder(id: "c", label: "c", cue: "", voice: "")), 0, "no voice: cue only")
    }

    // MARK: Alarm voices (maintainer 2026-11-24: several voices per alarm, 「乱序或者轮播」)

    /// The old single `voice` reads as a list of one; `voices` and `order` round-trip; bad lists are refused.
    func testVoicesListReadsTheOldSingleVoiceAndIsChecked() throws {
        let old = try item(#"{"id":"a","name":"a","rule":{"every":30},"voice":"builtin:water"}"#)
        XCTAssertEqual(old.voices, [AlarmVoice(path: "builtin:water")]); XCTAssertEqual(old.order, .shuffle)
        let new = try item(#"{"id":"a","name":"a","rule":{"every":30},"order":"rotate","voices":[{"path":"builtin:water"},{"path":"builtin:stand","enabled":false}]}"#)
        XCTAssertEqual(new.voices, [AlarmVoice(path: "builtin:water"), AlarmVoice(path: "builtin:stand", enabled: false)]); XCTAssertEqual(new.order, .rotate)
        XCTAssertEqual(new.json["order"] as? String, "rotate")
        XCTAssertNil(new.json["voice"], "only voices is written")
        let written = try JSONSerialization.data(withJSONObject: ["schemaVersion": 1, "reminders": ["items": [new.json]]])
        XCTAssertEqual(try Configuration.validated(written).reminders.items?.first, new)
        for body in [#""voice":"builtin:water","voices":[]"#, #""voices":[{"path":"builtin:water"},{"path":"builtin:water"}]"#,
                     #""voices":[{"path":"builtin:lunch"}]"#, #""voices":[{"path":"builtin:water","on":true}]"#, #""order":"random""#] {
            XCTAssertThrowsError(try validated(#""reminders":{"items":[{"id":"a","name":"a","rule":{"every":30},"# + body + "}]}"), body)
        }
    }

    private func alarm(_ order: ReminderVoiceOrderKind, _ voices: [(String, Bool)]) -> ReminderItem {
        ReminderItem(id: "a", name: "a", rule: .every(minutes: 30), voices: voices.map { AlarmVoice(path: $0.0, enabled: $0.1) }, order: order)
    }

    /// Rotate: list order, round and round, skipping voices switched off; carries on from the last one after edits.
    func testRotateGoesInListOrderAndSkipsVoicesSwitchedOff() {
        let order = ReminderVoiceOrder()
        var item = alarm(.rotate, [("x", true), ("y", false), ("z", true)])
        XCTAssertEqual((0..<4).map { _ in order.next(item) }, ["x", "z", "x", "z"])
        item.voices[1].enabled = true
        XCTAssertEqual((0..<3).map { _ in order.next(item) }, ["x", "y", "z"], "after z comes x, then the voice switched back on")
        item.voices.removeFirst()
        XCTAssertEqual(order.next(item), "y", "the last played is gone: start from the top")
        XCTAssertEqual(order.next(alarm(.rotate, [("x", false)])), "", "nothing switched on: the cue only")
    }

    /// Shuffle: every switched-on voice once per round, and a round never opens with the voice just played.
    func testShufflePlaysEachVoiceOncePerRoundWithoutRepeatingAcrossRounds() {
        let order = ReminderVoiceOrder()
        order.shuffled = { $0.reversed() }
        let item = alarm(.shuffle, [("x", true), ("y", true), ("z", true), ("off", false)])
        XCTAssertEqual((0..<3).map { _ in order.next(item) }, ["z", "y", "x"])
        // The next round would open with z… which is not the last (x): it stands.
        XCTAssertEqual(order.next(item), "z")
        // Rounds always drawn as [y, x]: after a round ending in x, the next would open with… y; one ending in y swaps.
        let two = alarm(.shuffle, [("x", true), ("y", true)]), fixed = ReminderVoiceOrder()
        fixed.shuffled = { _ in ["y", "x"] }
        XCTAssertEqual((0..<4).map { _ in fixed.next(two) }, ["y", "x", "y", "x"])
        fixed.shuffled = { _ in ["x", "y"] }
        XCTAssertEqual(fixed.next(two), "y", "drawn [x, y] right after x: opens with y instead")
    }

    /// Where each alarm stands survives a restart; alarms gone from the list are forgotten.
    func testTheTurnIsRememberedAcrossLaunches() throws {
        let name = "reminder-voice-order-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name)); defer { defaults.removePersistentDomain(forName: name) }
        let item = alarm(.rotate, [("x", true), ("y", true), ("z", true)])
        _ = ReminderVoiceOrder(defaults: defaults).next(item)
        let again = ReminderVoiceOrder(defaults: defaults)
        XCTAssertEqual(again.next(item), "y")
        again.keep(only: [])
        XCTAssertEqual(ReminderVoiceOrder(defaults: defaults).next(item), "x")
    }

    /// 试听 the alarm: its next voice, moving the turn on; 试听 one voice: that voice only, the turn untouched.
    func testPreviewPlaysTheNextVoiceOrOneVoice() throws {
        let service = ReminderService(), reminders = Reminders(service: service)
        var said: [String] = []
        service.log = { _ in }; service.gap = 0
        service.port = .init(cue: { _ in 0 }, voice: { said.append($0.voice); return 0 }, stop: {})
        let config = try validated(#""reminders":{"gapSeconds":0,"items":[{"id":"a","name":"a","rule":{"every":30},"order":"rotate","voices":[{"path":"builtin:water"},{"path":"builtin:stand","enabled":false}]}]}"#)
        reminders.configured = { config.reminders.items }; reminders.settings = { config.reminders }
        reminders.tick(at: 0, stand: 30, water: 60)
        var now = 1.0
        func play(_ voice: String? = nil) -> Bool { defer { now += 1; reminders.tick(at: now); now += 1; reminders.tick(at: now) }; return reminders.test("a", voice: voice, at: now) }
        XCTAssertTrue(play()); XCTAssertTrue(play("builtin:stand")); XCTAssertTrue(play())
        XCTAssertFalse(play("builtin:battery-low"), "not one of its voices")
        XCTAssertEqual(said, ["builtin:water", "builtin:stand", "builtin:water"])
    }
}
