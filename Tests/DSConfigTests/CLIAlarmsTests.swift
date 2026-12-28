import XCTest
@testable import DSConfig

/// AC-COVER B5: `dsctl alarms`, `alarm …`, `voices`, `voice …` and `try alarm|voice`, on a configuration in a
/// temporary folder whose `assets/` is the test's own. The clock is Friday 2027-01-15 08:00 UTC.
final class CLIAlarmsTests: XCTestCase {
    var lab: CLILab!
    var host: Host!
    var saved: Assets!

    override func setUp() {
        lab = CLILab()
        host = Host(lab)
        saved = Assets.shared
        Assets.shared = Assets(root: lab.folder)
    }
    override func tearDown() { Assets.shared = saved }

    /// The App's side: what it was asked to play, time or write.
    final class Host: CLIHost, CLIAlarmService, CLIVoiceService {
        let lab: CLILab
        var plays = true
        var tried: [(id: String, voice: String?)] = []
        var timers: [(id: String, action: String)] = []
        var timerLeft: Double? = 1500
        var decoded: [Float] = []
        var saves: [(name: String, replace: Bool)] = []
        var removed: [String] = [], trashed: [String] = [], played: [String] = []
        init(_ lab: CLILab) { self.lab = lab }
        var current: Configuration { lab.current }
        var history: ConfigHistory? { lab.history }
        var callFolder: URL? { lab.callFolder }
        var runtime: CLIRuntime { lab.runtime }
        var canWrite: Bool { lab.canWrite }
        func commit(_ request: ConfigCommitRequest, completion: @escaping (ConfigCommitResult) -> Void) { lab.commit(request, completion: completion) }
        func skillStatus() -> [String: Any] { lab.skillStatus() }

        func tryAlarm(_ id: String, voice: String?) -> Bool { tried.append((id, voice)); return plays }
        func alarmTimer(_ id: String, _ action: String) -> Double? { timers.append((id, action)); return timerLeft }
        func decodeInbox(_ name: String) throws -> [Float] { decoded }
        func saveVoice(name: String, samples: [Float], replace: Bool) throws -> String {
            saves.append((name, replace))
            let path = "assets/voice/\(name).wav"
            try CLIAlarmsTests.write(samples, to: path, in: lab.folder)
            return path
        }
        func copyVoice(_ path: String, as name: String) throws -> String {
            let copy = "assets/voice/\(name).wav"
            try FileManager.default.copyItem(at: lab.folder.appendingPathComponent(path), to: lab.folder.appendingPathComponent(copy))
            return copy
        }
        func removeVoice(_ path: String) { removed.append(path); try? FileManager.default.removeItem(at: lab.folder.appendingPathComponent(path)) }
        func trashVoice(_ path: String) throws { trashed.append(path); try FileManager.default.removeItem(at: lab.folder.appendingPathComponent(path)) }
        func playVoice(_ path: String) -> Double { played.append(path); return plays ? 1.5 : 0 }

        @discardableResult
        func dsctl(_ line: String, inbox: String? = nil) -> CLIReply {
            var request = CLIRequest(words: try! CLIWords.split(line))
            request.inbox = inbox
            let engine = CLIEngine(host: self)
            engine.now = { [lab] in lab.clock }
            engine.calendar = CLILab.utc
            var reply: CLIReply?
            engine.run(request) { reply = $0 }
            lab.clock += 2
            return reply!
        }
    }

    /// 48 kHz mono 16-bit wav, as Workshop writes.
    static func write(_ samples: [Float], to path: String, in root: URL) throws {
        var data = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        let bytes = UInt32(samples.count * 2)
        data.append(contentsOf: Array("RIFF".utf8)); u32(36 + bytes); data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1); u32(48_000); u32(96_000); u16(2); u16(16)
        data.append(contentsOf: Array("data".utf8)); u32(bytes)
        for s in samples { u16(UInt16(bitPattern: Int16((max(-1, min(1, s)) * 32767).rounded()))) }
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }
    /// `quiet` seconds of silence, `loud` of a tone, `quiet` of silence.
    static func clip(quiet: Double, loud: Double) -> [Float] {
        let q = [Float](repeating: 0, count: Int(quiet * 48_000))
        return q + (0..<Int(loud * 48_000)).map { Float(sin(Double($0) * 2 * .pi * 440 / 48_000) * 0.5) } + q
    }
    func voice(_ name: String, seconds: Double = 1) throws {
        try Self.write(Self.clip(quiet: 0, loud: seconds), to: "assets/voice/\(name).wav", in: lab.folder)
    }
    var items: [ReminderItem] { CLIAlarms.items(lab.current) }

    // MARK: Reading

    func testTheListSaysWhenEachRingsAndWhichRingTogether() {
        let list = host.dsctl("alarms")
        XCTAssertEqual(list.code, "OK", list.text)
        XCTAssertEqual(list.lines.first, "4 reminders, 4 on · volume 100% · 3s between two")
        XCTAssertTrue(list.text.contains("These are the built-in reminders"), list.text)
        XCTAssertTrue(list.text.contains("every 30m from 09:00 to 17:00 · every-day · only-if-used 15m · voice builtin:stand · next today 09:30"), list.text)
        XCTAssertTrue(list.text.contains("battery below 20% · voice builtin:battery-low"), list.text)
        XCTAssertTrue(list.text.contains("Rings with others today 10:00: stand, water, in that order, 3s apart"), list.text)
        XCTAssertEqual((list.data["alarms"] as? [[String: Any]])?.count, 4)
        XCTAssertEqual(list.data["edited"] as? Bool, false)

        let one = host.dsctl("alarm stand")
        XCTAssertEqual(one.code, "OK", one.text)
        XCTAssertTrue(one.text.contains("Next: today 09:30 (in 1h 30m)"), one.text)
        XCTAssertTrue(one.text.contains("only-if-used  15m · skipped unless the controller was used in the last 15m"), one.text)
        XCTAssertTrue(one.text.contains("dsctl try alarm stand"), one.text)
        // A name only one alarm has works too; one that is no alarm is said with the nearest.
        XCTAssertEqual(host.dsctl("alarm " + items[1].name).code, "OK")
        let none = host.dsctl("alarm stnd")
        XCTAssertEqual(none.code, "NO_ALARM")
        XCTAssertTrue(none.text.contains("Did you mean: stand?"), none.text)
        XCTAssertEqual(lab.writes, 0)
    }

    // MARK: Writing

    func testTheFirstWriteStoresTheBuiltInListAndSaysSo() throws {
        let added = host.dsctl("alarm add at 08:00 21:00 --name 吃药 --days weekdays")
        XCTAssertEqual(added.code, "OK", added.text)
        XCTAssertTrue(added.text.contains("Added reminder r1 吃药: at 08:00 21:00 · weekdays · no voice"), added.text)
        XCTAssertTrue(added.text.contains("The built-in reminders are now stored in the file"), added.text)
        XCTAssertTrue(added.text.contains("Next: today 21:00 (in 13h)"), added.text)
        XCTAssertTrue(added.text.contains("dsctl alarm set r1 only-if-used 15m"), added.text)
        XCTAssertTrue(added.lines.last?.hasPrefix("Undo: dsctl undo") == true, added.text)
        let stored = try XCTUnwrap(lab.current.reminders.items)
        XCTAssertEqual(stored.map(\.id), ["stand", "water", "battery-low", "battery-critical", "r1"])
        XCTAssertEqual(stored[4].rule, .at([480, 1260]))
        XCTAssertEqual(stored[4].days, Set(1...5))
        // The four built in, as they were.
        XCTAssertEqual(Array(stored.prefix(4)), ReminderItem.legacy(lab.current.parameters).map { item in
            var item = item; item.name = stored.first { $0.id == item.id }!.name; return item
        })

        let again = host.dsctl("alarm add every 45m --name 站")
        XCTAssertEqual(again.code, "OK", again.text)
        XCTAssertFalse(again.text.contains("now stored"), "said once")
        XCTAssertEqual(lab.current.reminders.items?.last?.id, "r2")
        XCTAssertEqual(lab.writes, 2)
    }

    func testSetChangesOnePartAndSaysBeforeAndAfter() {
        let water = items[1]
        let days = host.dsctl("alarm set water days weekends")
        XCTAssertEqual(days.code, "OK", days.text)
        XCTAssertTrue(days.text.contains("reminder water \(water.name): days every-day → weekends"), days.text)
        XCTAssertEqual(host.dsctl("alarm set water days sat,sun").code, "UNCHANGED")
        let rule = host.dsctl("alarm set water every 2h from 10:00 to 16:00")
        XCTAssertTrue(rule.text.contains("every 1h from 09:00 to 17:00 → every 2h from 10:00 to 16:00"), rule.text)
        let off = host.dsctl("alarm off water")
        XCTAssertTrue(off.text.contains("reminder water \(water.name): on → off"), off.text)
        XCTAssertEqual(host.dsctl("alarm off water").code, "UNCHANGED")
        XCTAssertTrue(host.dsctl("alarm water").text.contains("It is off and does not ring. Turn it on: dsctl alarm on water"))
        let removed = host.dsctl("alarm remove water")
        XCTAssertTrue(removed.text.contains("Removed reminder water \(water.name)"), removed.text)
        XCTAssertFalse(items.contains { $0.id == "water" })

        let misspelt = host.dsctl("alarm set stand volme 50")
        XCTAssertEqual(misspelt.code, "NO_FIELD")
        XCTAssertTrue(misspelt.text.contains("Did you mean: volume?"), misspelt.text)
        XCTAssertEqual(host.dsctl("alarm set stand volume 120%").code, "BAD_VALUE")
        XCTAssertEqual(host.dsctl("alarm set stand light nope").code, "NO_LIGHT")
        XCTAssertEqual(host.dsctl("alarm set stand cue nope").code, "NO_CUE")
        XCTAssertEqual(host.dsctl("alarm add at 25:00 --name z").code, "BAD_VALUE")
        XCTAssertEqual(host.dsctl("alarm add at 08:00").code, "USAGE")
        XCTAssertEqual(host.dsctl("alarm add sometimes --name z").code, "BAD_VALUE")
        XCTAssertEqual(host.dsctl("alarm add battery below 30% again-at 20% --name z").code, "BAD_VALUE")
        XCTAssertEqual(host.dsctl("alarm add every 45m --name z --days funday").code, "BAD_VALUE")
        let check = host.dsctl("alarm set stand priority 5 --check")
        XCTAssertEqual(check.code, "CHECKED", check.text)
        XCTAssertTrue(check.text.contains("priority 0 → 5"), check.text)
    }

    func testRepliesSayARuleItsWindowNeverLetsRing() {
        host.dsctl("alarm add at 07:00 --name early")
        let narrowed = host.dsctl("alarm set r1 window 09:00-17:00")
        XCTAssertEqual(narrowed.code, "OK", narrowed.text)
        XCTAssertTrue(narrowed.text.contains("It never rings: 07:00 is outside its window 09:00–17:00"), narrowed.text)
        XCTAssertTrue(narrowed.text.contains("Widen its window: dsctl alarm set r1 window all-day"), narrowed.text)
        XCTAssertTrue(host.dsctl("alarms").text.contains("never rings"))
        let every = host.dsctl("alarm add every 2h from 09:00 to 10:00 --name x")
        XCTAssertTrue(every.text.contains("It never rings: every 2h is longer than its window 09:00–10:00"), every.text)
    }

    func testAlarmsDueTogetherPlayHigherPriorityFirst() {
        host.dsctl("alarm add at 12:10 --name a")
        let b = host.dsctl("alarm add at 12:10 --name b --priority 5")
        XCTAssertTrue(b.text.contains("Rings with others today 12:10: r2 b, r1 a, in that order, 3s apart"), b.text)
        host.dsctl("set alarm-gap 5s")
        XCTAssertTrue(host.dsctl("alarm r1").text.contains("r2 b, r1 a, in that order, 5s apart"))
    }

    func testBatteryAndTimerAlarms() {
        let battery = host.dsctl("alarm add battery below 25% --name low")
        XCTAssertTrue(battery.text.contains("falls below 25%, and not again until it is back at 35%"), battery.text)
        XCTAssertFalse(battery.text.contains("only-if-used"), "a battery alarm does not wait for use")

        let timer = host.dsctl("alarm add after 25m repeating --name pomodoro")
        XCTAssertTrue(timer.text.contains("A timer: it rings 25m after it is started. Start it: dsctl alarm timer r2 start"), timer.text)
        let started = host.dsctl("alarm timer r2 start")
        XCTAssertEqual(started.code, "OK", started.text)
        XCTAssertTrue(started.text.contains("Started r2 pomodoro: it rings today 08:25 (in 25m)"), started.text)
        XCTAssertEqual(host.timers.last?.action, "start")
        host.timerLeft = 600
        XCTAssertTrue(host.dsctl("alarm timer r2 pause").text.contains("with 10m left"))
        XCTAssertEqual(host.dsctl("alarm timer stand start").code, "NOT_TIMER")
        host.timerLeft = nil
        XCTAssertEqual(host.dsctl("alarm timer r2 stop").code, "NOT_LOADED")
        XCTAssertEqual(host.timers.last?.action, "reset", "stop is the App's reset")
        host.dsctl("alarm off r2")
        XCTAssertEqual(host.dsctl("alarm timer r2 start").code, "OFF")
        XCTAssertEqual(lab.dsctl("alarm timer stand start").code, "NOT_TIMER")
    }

    func testTryAlarmPlaysWithoutSaving() throws {
        let played = host.dsctl("try alarm stand")
        XCTAssertEqual(played.code, "OK", played.text)
        XCTAssertTrue(played.text.contains("Played reminder stand \(items[0].name): cue reminder-stand · voice builtin:stand"), played.text)
        XCTAssertEqual(host.tried.last?.id, "stand")
        XCTAssertEqual(host.dsctl("try alarm stand --voice builtin:water").code, "NO_VOICE", "not one of its voices")
        host.plays = false
        XCTAssertEqual(host.dsctl("try alarm stand").code, "NOT_PLAYED")
        XCTAssertEqual(lab.dsctl("try alarm stand").code, "NEEDS_APP", "dsctl alone cannot play")
        XCTAssertEqual(lab.writes, 0)
    }

    func testSharedSettings() {
        XCTAssertEqual(host.dsctl("set alarm-volume 80%").code, "OK")
        XCTAssertEqual(lab.current.parameters.reminderVolume, 80)
        XCTAssertEqual(host.dsctl("set alarm-volume +5").code, "OK")
        XCTAssertEqual(lab.current.parameters.reminderVolume, 85)
        XCTAssertEqual(host.dsctl("set alarm-volume +20%").code, "BAD_VALUE", "85 × 1.2 is past 100%")
        XCTAssertEqual(host.dsctl("set alarm-gap 5s").code, "OK")
        XCTAssertEqual(lab.current.reminders.gapSeconds, 5)
        let shown = host.dsctl("settings alarms --all")
        XCTAssertTrue(shown.text.contains("alarm-volume  85%"), shown.text)
        XCTAssertTrue(shown.text.contains("alarm-lead"), shown.text)
        XCTAssertTrue(host.dsctl("alarms").lines.first?.contains("volume 85% · 5s between two") == true)
    }

    // MARK: Voices

    func testAnAlarmSaysAVoiceFileByItsName() throws {
        try voice("吃药", seconds: 1.5)
        let added = host.dsctl("alarm add at 08:00 --name m --voice 吃药")
        XCTAssertEqual(added.code, "OK", added.text)
        XCTAssertEqual(lab.current.reminders.items?.last?.voices, [AlarmVoice(path: "assets/voice/吃药.wav")])
        XCTAssertTrue(added.text.contains("voice 吃药"), added.text)
        XCTAssertTrue(host.dsctl("alarm r1").text.contains("吃药 (1.5s)"))
        XCTAssertEqual(host.dsctl("alarm set r1 voice add builtin:water").code, "OK")
        let off = host.dsctl("alarm set r1 voice off 吃药")
        XCTAssertTrue(off.text.contains("voices 吃药, builtin:water · order shuffle → voices 吃药 (off), builtin:water"), off.text)
        XCTAssertEqual(host.dsctl("alarm set r1 voice nope").code, "NO_VOICE")

        let voices = host.dsctl("voices")
        XCTAssertTrue(voices.text.contains("吃药  1.5s  used by r1 m"), voices.text)
        let inUse = host.dsctl("voice remove 吃药")
        XCTAssertEqual(inUse.code, "IN_USE")
        XCTAssertTrue(inUse.text.contains("dsctl alarm set r1 voice remove '吃药'"), inUse.text)
        XCTAssertEqual(host.dsctl("voice remove builtin:stand").code, "BUILT_IN")
        // Gone from the folder: the validator refuses an alarm that names it.
        try FileManager.default.removeItem(at: lab.folder.appendingPathComponent("assets/voice/吃药.wav"))
        XCTAssertEqual(host.dsctl("alarm set r1 priority 3").code, "INVALID")
    }

    func testImportSavesTheCutAndSaysWhereTheSoundIs() throws {
        host.decoded = Self.clip(quiet: 1, loud: 2)
        let saved = host.dsctl("voice import ~/Desktop/hello.m4a", inbox: "0123456789abcdef0123456789abcdef.m4a")
        XCTAssertEqual(saved.code, "OK", saved.text)
        XCTAssertEqual(saved.lines.first, "Saved voice hello (4.0s), assets/voice/hello.wav")
        XCTAssertTrue(saved.text.contains("Sound from 1.0s to 3.0s"), saved.text)
        XCTAssertTrue(saved.text.contains("--replace --from 0.9s --to 3.1s"), saved.text)
        XCTAssertEqual(saved.lines.last, "Undo: dsctl voice remove hello")
        XCTAssertEqual(host.saves.last?.replace, false)

        let taken = host.dsctl("voice import ~/Desktop/hello.m4a", inbox: "0123456789abcdef0123456789abcdef.m4a")
        XCTAssertEqual(taken.code, "TAKEN")
        let cut = host.dsctl("voice import ~/Desktop/hello.m4a --replace --from 0.9s --to 3100ms", inbox: "0123456789abcdef0123456789abcdef.m4a")
        XCTAssertEqual(cut.code, "OK", cut.text)
        XCTAssertEqual(cut.lines.first, "Replaced voice hello (2.2s), assets/voice/hello.wav")
        XCTAssertFalse(cut.text.contains("--replace --from"), "nothing left to cut")
        XCTAssertEqual(host.saves.last?.replace, true)

        host.decoded = Self.clip(quiet: 0, loud: 25)
        let long = host.dsctl("voice import long.wav", inbox: "0123456789abcdef0123456789abcdef.wav")
        XCTAssertEqual(long.code, "TOO_LONG")
        XCTAssertTrue(long.text.contains("That is 25.0s; a voice is at most 20s"), long.text)
        XCTAssertTrue(long.text.contains("dsctl voice import long.wav --from 0.0s --to 20.0s"), long.text)
        host.decoded = [Float](repeating: 0, count: 48_000)
        XCTAssertEqual(host.dsctl("voice import quiet.wav", inbox: "0123456789abcdef0123456789abcdef.wav").code, "SILENT")
        XCTAssertEqual(host.dsctl("voice import a.wav --name .x", inbox: "0123456789abcdef0123456789abcdef.wav").code, "BAD_NAME")
        XCTAssertEqual(host.dsctl("voice import a.wav").code, "NO_FILE", "the copy did not reach the App")
        XCTAssertEqual(lab.dsctl("voice import a.wav").code, "NEEDS_APP")
        XCTAssertEqual(lab.writes, 0, "a voice file is no change of the configuration")
    }

    func testRenameTakesTheAlarmsAlong() throws {
        try voice("hello")
        host.dsctl("alarm add at 08:00 --name m --voice hello")
        let writes = lab.writes
        let renamed = host.dsctl("voice rename hello hi")
        XCTAssertEqual(renamed.code, "OK", renamed.text)
        XCTAssertEqual(renamed.lines.first, "Renamed voice hello → hi")
        XCTAssertTrue(renamed.text.contains("reminder r1 m: voice hello → voice hi"), renamed.text)
        XCTAssertEqual(renamed.lines.last, "Undo: dsctl voice rename hi hello")
        XCTAssertEqual(renamed.lines.filter { $0.hasPrefix("Undo:") }.count, 1)
        XCTAssertEqual(lab.writes, writes + 1)
        XCTAssertEqual(lab.current.reminders.items?.last?.voices.first?.path, "assets/voice/hi.wav")
        XCTAssertEqual(host.removed, ["assets/voice/hello.wav"])

        // Not written (dsctl's host cannot write): the copy goes, nothing moved.
        lab.canWrite = false
        XCTAssertEqual(host.dsctl("voice rename hi hey").code, "OFFLINE")
        XCTAssertEqual(host.removed.last, "assets/voice/hey.wav")
        XCTAssertTrue(FileManager.default.fileExists(atPath: lab.folder.appendingPathComponent("assets/voice/hi.wav").path))
        lab.canWrite = true

        // Unused: only the file.
        try voice("spare")
        let spare = host.dsctl("voice rename spare extra")
        XCTAssertEqual(spare.lines, ["Renamed voice spare → extra", "Undo: dsctl voice rename extra spare"])
        XCTAssertEqual(host.dsctl("voice rename extra hi").code, "TAKEN")
        let trashed = host.dsctl("voice remove extra")
        XCTAssertEqual(trashed.code, "OK", trashed.text)
        XCTAssertEqual(trashed.lines.first?.hasPrefix("Moved voice extra to the "), true)
        XCTAssertEqual(host.trashed, ["assets/voice/extra.wav"])
    }

    func testTryVoice() throws {
        try voice("hello")
        let played = host.dsctl("try voice hello")
        XCTAssertEqual(played.lines, ["Played hello (1.5s) on the controller"])
        XCTAssertEqual(host.played, ["assets/voice/hello.wav"])
        XCTAssertEqual(host.dsctl("try voice stand").code, "OK", "a built-in voice by its bare name")
        XCTAssertEqual(host.played.last, "builtin:stand")
        host.plays = false
        XCTAssertEqual(host.dsctl("try voice hello").code, "NOT_PLAYED")
    }

    func testSoundSpan() {
        XCTAssertNil(CLIVoices.sound([Float](repeating: 0, count: 4800)))
        let span = CLIVoices.sound(Self.clip(quiet: 0.5, loud: 1))
        XCTAssertEqual(span?.start ?? 0, 0.5, accuracy: 0.011)
        XCTAssertEqual(span?.end ?? 0, 1.5, accuracy: 0.011)
    }

    func testSpellingsReadBack() throws {
        XCTAssertEqual(CLIAlarms.spanText(minutes: 45), "45m")
        XCTAssertEqual(CLIAlarms.spanText(minutes: 90), "1h30m")
        XCTAssertEqual(try CLIAlarms.minutes("1h30m", 1...600), 90)
        XCTAssertEqual(try CLIAlarms.minutes("90", 1...600), 90)
        XCTAssertEqual(try CLIAlarms.minutes("2h", 1...600), 120)
        XCTAssertThrowsError(try CLIAlarms.minutes("0m", 1...600))
        XCTAssertEqual(try CLIAlarms.days("mon,wed,fri"), [1, 3, 5])
        XCTAssertEqual(CLIAlarms.daysText([1, 3, 5]), "mon,wed,fri")
        XCTAssertEqual(CLIAlarms.daysText(Set(1...5)), "weekdays")
        XCTAssertEqual(try CLIAlarms.window(["all-day"]).end, 1440)
        XCTAssertEqual(try CLIAlarms.window(["09:00", "24:00"]).end, 1440)
        // What a reply prints is what `alarm set` takes back.
        for words in ["at 08:00 21:00", "every 45m from 09:00 to 18:00", "battery below 20%", "battery below 20% again-at 50%", "after 25m repeating"] {
            let (rule, window) = try CLIAlarms.rule(words.split(separator: " ").map(String.init))
            var item = ReminderItem(id: "x", name: "x", rule: rule)
            if let window { item.window = window }
            XCTAssertEqual(CLIAlarms.ruleText(item), words)
        }
    }

    // MARK: The inbox

    func testTheInboxTakesACopyOnlyTheAppReads() throws {
        let folder = lab.folder.appendingPathComponent("inbox")
        try FileManager.default.createDirectory(at: lab.folder, withIntermediateDirectories: true)
        let source = lab.folder.appendingPathComponent("a.M4A")
        try Data([1, 2, 3]).write(to: source)
        let name = try ToolInbox.put(source, folder: folder)
        XCTAssertTrue(ToolInbox.valid(name), name)
        XCTAssertTrue(name.hasSuffix(".m4a"))
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: folder.path)[.posixPermissions] as? Int, 0o700)
        let copy = try ToolInbox.file(name, folder: folder)
        XCTAssertEqual(try Data(contentsOf: copy), Data([1, 2, 3]))
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: copy.path)[.posixPermissions] as? Int, 0o600)
        XCTAssertThrowsError(try ToolInbox.file("../a.m4a", folder: folder))
        XCTAssertThrowsError(try ToolInbox.put(lab.folder, folder: folder)) { XCTAssertEqual($0 as? ToolInbox.Failure, .notFile) }
        XCTAssertThrowsError(try ToolInbox.put(lab.folder.appendingPathComponent("none"), folder: folder)) { XCTAssertEqual($0 as? ToolInbox.Failure, .unreadable) }
        // A link put in its place is not followed.
        let link = "abcdefabcdefabcdefabcdefabcdefab.wav"
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent(link), withDestinationURL: source)
        XCTAssertThrowsError(try ToolInbox.file(link, folder: folder)) { XCTAssertEqual($0 as? ToolInbox.Failure, .notFile) }
        ToolInbox.sweep(folder: folder, now: Date().addingTimeInterval(7200))
        XCTAssertThrowsError(try ToolInbox.file(name, folder: folder), "an hour old: swept")
        ToolInbox.remove(link, folder: folder)

        // The call carries the name, and only a name `put` could have given.
        var request = CLIRequest(words: ["voice", "import", "a.m4a"])
        request.inbox = name
        XCTAssertEqual(try ToolWire.parse(ToolWire.request(request)).inbox, name)
        request.inbox = "../../etc/passwd"
        XCTAssertNil(try ToolWire.parse(ToolWire.request(request)).inbox)
        XCTAssertEqual(CLICommands.handedFile(["voice", "import", "/tmp/a.wav", "--name", "x"]), "/tmp/a.wav")
        XCTAssertNil(CLICommands.handedFile(["alarms"]))
        XCTAssertNil(CLICommands.handedFile(["voice", "rename", "a", "b"]))
    }

    /// `usage --days` still counts days; `alarm add --days` names them.
    func testDaysIsACountForUsage() {
        XCTAssertEqual(lab.dsctl("usage --days 7").code, "OK")
        XCTAssertEqual(lab.dsctl("usage --days weekdays").code, "BAD_VALUE")
    }
}
