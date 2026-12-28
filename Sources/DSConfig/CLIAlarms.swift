import Foundation

/// AC-COVER B5: what only the App can do with an alarm: play it now, and run a timer alarm's clock.
package protocol CLIAlarmService {
    /// Plays alarm `id` of the list the App runs, through its queue: the cue, its next voice (or `voice`, one of its
    /// own) and its light. False when nothing played (no controller, another Mac drives it, the list has no `id` yet).
    func tryAlarm(_ id: String, voice: String?) -> Bool
    /// Starts, pauses or stops (`reset`: back to the full time) a timer alarm (`after`); the seconds left, nil when the running list has no such timer.
    func alarmTimer(_ id: String, _ action: String) -> Double?
}

/// AC-COVER B5 (coverage.md §二 2): the alarms (`reminders.items`). One id each (`stand`, `r6`), one spelling for each
/// rule (`at 08:00 21:00`, `every 45m from 09:00 to 18:00`, `battery below 20% again-at 30%`, `after 25m repeating`)
/// and for the days (`every-day`, `weekdays`, `weekends`, `mon,wed,fri`); replies print the same spellings. Every reply
/// about an alarm says what the App's own schedule (`ReminderSchedule.swift`) makes of it: when it rings next, which
/// alarms ring in the same minute and in what order, and a rule its window never lets ring.
///
/// A file whose list was never edited runs the four built-in alarms, made from the old parameters. The first write
/// stores those four in the list as they are (the reply says so); from then on the old parameters are not read.
package enum CLIAlarms {
    static let addOptions: Set<String> = ["--name", "--days", "--voice", "--cue", "--light", "--volume", "--priority", "--only-if-used"]

    static let commands: [CLICommand] = [
        .read("alarms", "dsctl alarms", most: 0) { c in overview(c) },
        .read("alarm", "dsctl alarm <id>", most: 1) { c in try show(c) },
        .edit("alarm add", "dsctl alarm add <at …|every …|battery below …|after …> [from HH:MM to HH:MM] --name <name> [--days D] [--voice V] [--cue C] [--light L] [--volume 80%] [--priority 0-9] [--only-if-used 15m] [--check]",
              options: addOptions) { c, draft in try add(c, &draft) },
        .edit("alarm set", "dsctl alarm set <id> <field> <value…> [--check]") { c, draft in try set(c, &draft) },
        .edit("alarm on", "dsctl alarm on <id> [--check]", most: 1) { c, draft in try turn(c, on: true, &draft) },
        .edit("alarm off", "dsctl alarm off <id> [--check]", most: 1) { c, draft in try turn(c, on: false, &draft) },
        .edit("alarm remove", "dsctl alarm remove <id> [--check]", most: 1) { c, draft in try remove(c, &draft) },
        .read("alarm timer", "dsctl alarm timer <id> start|pause|stop", most: 2) { c in try timer(c) },
        .read("try alarm", "dsctl try alarm <id> [--voice V]", options: ["--voice"], most: 1) { c in try tryAlarm(c) },
    ]

    /// What `alarm set` changes, besides a rule (`alarm set r6 at 08:30`).
    static let fields = ["window", "days", "name", "voice", "order", "cue", "light", "volume", "priority", "only-if-used"]
    static let ruleWords = ["at", "every", "battery", "after"]

    // MARK: The list

    /// The list in effect. The built-in four are named in DS Control's language, as the App names them.
    package static func items(_ c: Configuration) -> [ReminderItem] {
        c.reminders.items ?? L10n.using(L10n.appLanguage) { ReminderItem.legacy(c.parameters) }
    }

    static func find(_ word: String?, command: String, in c: Configuration) throws -> (index: Int, item: ReminderItem) {
        guard let word, !word.isEmpty else { throw CLIProblem.usage(command) }
        let list = items(c)
        if let index = list.firstIndex(where: { $0.id == word }) { return (index, list[index]) }
        // A name the user knows it by, when only one alarm has it.
        let named = list.indices.filter { list[$0].name == word }
        if named.count == 1 { return (named[0], list[named[0]]) }
        var lines = [L10n.t("cli.alarm.none.error", ["id": word])]
        if let near = CLISpell.nearest(word, in: list.map(\.id)) { lines.append(L10n.t("cli.nearest.hint", ["name": near])) }
        lines.append(L10n.t("cli.alarm.list.hint"))
        throw CLIProblem("NO_ALARM", subject: word, lines)
    }

    /// Writes the whole list; the first write of a never-edited file says that the built-in four are now in it.
    static func write(_ list: [ReminderItem], changed id: String?, _ draft: inout CLIDraft) throws {
        if let id, let item = list.first(where: { $0.id == id }) { try check(item) }
        let expanded = draft.configuration.reminders.items == nil
        try draft.change { doc in doc.set(["reminders", "items"], list.map(\.json)) }
        if expanded { draft.notes.append(L10n.t("cli.alarm.expanded.status")) }
    }

    /// The validator's word on one alarm (a voice file that is missing or too long), said about that alarm.
    static func check(_ item: ReminderItem) throws {
        do {
            var parser = try Configuration.Parser(JSONSerialization.data(withJSONObject: item.json))
            let json = try parser.parse()
            _ = try ReminderItem.parse(json, "alarm")
        } catch let invalid as Configuration.Invalid {
            var field = invalid.field
            if field.hasPrefix("alarm.") { field.removeFirst("alarm.".count) }
            field = field.replacingOccurrences(of: #"voices\[\d+\]\.path"#, with: "voice", options: .regularExpression)
            throw CLIProblem("INVALID", subject: item.id, [L10n.t("cli.alarm.invalid.error", ["id": item.id, "field": field, "reason": invalid.reason])])
        }
    }

    // MARK: Spellings

    /// ISO weekdays 1…7 as commands spell them.
    static let weekdayWords = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]   // l10n: data (the spellings `--days` takes)

    package static func daysText(_ days: Set<Int>) -> String {
        if days == ReminderItem.allDays { return "every-day" }   // l10n: data (a spelling)
        if days == Set(1...5) { return "weekdays" }   // l10n: data (a spelling)
        if days == [6, 7] { return "weekends" }   // l10n: data (a spelling)
        return days.sorted().map { weekdayWords[$0 - 1] }.joined(separator: ",")
    }
    static func days(_ text: String) throws -> Set<Int> {
        switch text.lowercased() {
        case "every-day", "everyday", "daily": return ReminderItem.allDays
        case "weekdays": return Set(1...5)
        case "weekends": return [6, 7]
        default:
            let parts = text.lowercased().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            let days = parts.compactMap { part in weekdayWords.firstIndex { part.hasPrefix($0) && $0.hasPrefix(String(part.prefix(3))) }.map { $0 + 1 } }
            guard !parts.isEmpty, days.count == parts.count, Set(days).count == days.count else {
                throw CLIProblem("BAD_VALUE", subject: text, [L10n.t("cli.alarm.days.error", ["value": text])])
            }
            return Set(days)
        }
    }

    /// `45m`, `1h`, `1h30m`, `90min`; a bare number is minutes.
    static func minutes(_ text: String, _ range: ClosedRange<Int>) throws -> Int {
        let t = text.lowercased()
        var value: Int?
        if let n = Int(t) { value = n }
        else if let match = t.range(of: #"^(?:(\d+)h)?(?:(\d+)(?:m|min))?$"#, options: .regularExpression), !t.isEmpty, match.lowerBound == t.startIndex {
            let hours = t.split(separator: "h", maxSplits: 1, omittingEmptySubsequences: false)
            let h = t.contains("h") ? Int(hours[0]) ?? 0 : 0
            let rest = t.contains("h") ? String(hours.count > 1 ? hours[1] : "") : t
            let m = Int(rest.replacingOccurrences(of: "min", with: "").replacingOccurrences(of: "m", with: "")) ?? 0
            value = h * 60 + m
        }
        guard let value, range.contains(value) else {
            throw CLIProblem("BAD_VALUE", subject: text, [L10n.t("cli.alarm.minutes.error", ["value": text, "low": spanText(minutes: range.lowerBound), "high": spanText(minutes: range.upperBound)])])
        }
        return value
    }
    /// Minutes as `minutes` reads them back: `45m`, `2h`, `1h30m`.
    package static func spanText(minutes m: Int) -> String {
        if m < 60 { return "\(m)m" }
        return m % 60 == 0 ? "\(m / 60)h" : "\(m / 60)h\(m % 60)m"
    }

    /// `08:00`, `8:00`; `24:00` only for a window's end.
    static func time(_ text: String, end: Bool = false) throws -> Int {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        if parts.count == 2, (1...2).contains(parts[0].count), parts[1].count == 2, let h = Int(parts[0]), let m = Int(parts[1]), m < 60,
           h < 24 || end && h == 24 && m == 0 {
            return h * 60 + m
        }
        throw CLIProblem("BAD_VALUE", subject: text, [L10n.t("cli.alarm.time.error", ["value": text, "last": end ? "24:00" : "23:59"])])
    }
    static func windowText(_ window: (start: Int, end: Int)) -> String {
        ReminderItem.clockText(window.start) + "–" + ReminderItem.clockText(window.end)
    }
    static func wholeDay(_ window: (start: Int, end: Int)) -> Bool { window.start == 0 && window.end == 1440 }

    /// `20%` or `20`.
    static func percent(_ text: String, field: String, _ range: ClosedRange<Int>) throws -> Int {
        let body = text.hasSuffix("%") ? String(text.dropLast()) : text
        guard let n = Int(body), range.contains(n) else {
            throw CLIProblem("BAD_VALUE", subject: text, [L10n.t("cli.alarm.percent.error", ["field": field, "value": text, "low": range.lowerBound, "high": range.upperBound])])
        }
        return n
    }

    /// The rule as `alarm add` and `alarm set` take it, with its window when that is not the whole day.
    package static func ruleText(_ item: ReminderItem) -> String {
        var text: String
        switch item.rule {
        case .at(let times): text = "at " + times.map(ReminderItem.clockText).joined(separator: " ")
        case .every(let minutes): text = "every " + spanText(minutes: minutes)
        case .battery(let percent, let rearm): text = "battery below \(percent)%" + (rearm == min(100, percent + 10) ? "" : " again-at \(rearm)%")
        case .after(let minutes, let repeats): text = "after " + spanText(minutes: minutes) + (repeats ? " repeating" : "")
        }
        if !wholeDay(item.window) { text += " from " + ReminderItem.clockText(item.window.start) + " to " + ReminderItem.clockText(item.window.end) }
        return text
    }

    /// `at 08:00 21:00 [from 09:00 to 18:00]` and the other three: the rule and the window it names, if any.
    static func rule(_ words: [String]) throws -> (rule: ReminderRule, window: (start: Int, end: Int)?) {
        func bad() -> CLIProblem {
            CLIProblem("BAD_VALUE", subject: words.joined(separator: " "), [L10n.t("cli.alarm.rule.error", ["words": words.joined(separator: " ")]), L10n.t("cli.alarm.rule.hint")])
        }
        var body = words.map { $0.lowercased() }, window: (Int, Int)?
        if let from = body.firstIndex(of: "from") {
            let tail = Array(body[from...])
            guard tail.count == 4, tail[2] == "to" else { throw CLIProblem("BAD_VALUE", subject: tail.joined(separator: " "), [L10n.t("cli.alarm.window.error")]) }
            window = try self.window([tail[1], tail[3]])
            body = Array(body[..<from])
        }
        guard let kind = body.first else { throw bad() }
        let rest = Array(body.dropFirst())
        let rule: ReminderRule
        switch kind {
        case "at":
            guard (1...12).contains(rest.count) else { throw CLIProblem("BAD_VALUE", subject: kind, [L10n.t("cli.alarm.atCount.error"), L10n.t("cli.alarm.rule.hint")]) }
            let times = try rest.map { try time($0) }
            guard Set(times).count == times.count else { throw CLIProblem("BAD_VALUE", subject: kind, [L10n.t("cli.alarm.atTwice.error")]) }
            rule = .at(times.sorted())
        case "every":
            guard rest.count == 1 else { throw bad() }
            rule = .every(minutes: try minutes(rest[0], 1...1440))
        case "battery":
            var tail = rest
            if tail.first == "below" { tail.removeFirst() }
            guard let first = tail.first else { throw bad() }
            let percent = try self.percent(first, field: "battery", 1...99)
            var rearm = min(100, percent + 10)
            if tail.count == 3, tail[1] == "again-at" { rearm = try self.percent(tail[2], field: "again-at", 2...100) }
            else if tail.count != 1 { throw bad() }
            guard rearm > percent else { throw CLIProblem("BAD_VALUE", subject: tail.last, [L10n.t("cli.alarm.rearm.error", ["percent": percent])]) }
            rule = .battery(percent: percent, rearm: rearm)
        case "after":
            guard (1...2).contains(rest.count), rest.count == 1 || ["repeating", "repeat"].contains(rest[1]) else { throw bad() }
            rule = .after(minutes: try minutes(rest[0], 1...600), repeats: rest.count == 2)
        default: throw bad()
        }
        return (rule, window)
    }

    /// `09:00 18:00`, `09:00-18:00`, `from 09:00 to 18:00`, `all-day`.
    static func window(_ words: [String]) throws -> (start: Int, end: Int) {
        var parts = words.map { $0.lowercased() }.filter { $0 != "from" && $0 != "to" }
        if parts == ["all-day"] || parts == ["whole-day"] { return (0, 1440) }
        if parts.count == 1 { parts = parts[0].split(whereSeparator: { $0 == "-" || $0 == "–" }).map(String.init) }
        guard parts.count == 2 else { throw CLIProblem("BAD_VALUE", subject: words.joined(separator: " "), [L10n.t("cli.alarm.window.error")]) }
        let start = try time(parts[0]), end = try time(parts[1], end: true)
        guard start < end else { throw CLIProblem("BAD_VALUE", subject: words.joined(separator: " "), [L10n.t("cli.alarm.window.error")]) }
        return (start, end)
    }

    static func checkName(_ name: String) throws -> String {
        guard name.range(of: #"^[^\x00-\x1f]{1,40}$"#, options: .regularExpression) != nil else {
            throw CLIProblem("BAD_NAME", subject: name, [L10n.t("cli.alarm.badName.error", ["name": name])])
        }
        return name
    }
    /// A cue an alarm may open with: any voice-coil cue (`dsctl cues`).
    static func cue(_ name: String, in c: Configuration) throws -> String {
        guard c.haptics.cues[name] != nil || ConfigNames.shipped.cues.contains(name) else {
            var lines = [L10n.t("cli.feel.noCue.error", ["cue": name])]
            if let near = CLISpell.nearest(name, in: c.haptics.cueNames) { lines.append(L10n.t("cli.nearest.hint", ["name": near])) }
            lines.append(L10n.t("cli.cue.list.hint"))
            throw CLIProblem("NO_CUE", subject: name, lines)
        }
        return name
    }
    static func light(_ name: String) throws -> String? {
        if name == "none" { return nil }
        let states = ConfigNames.shipped.lightStates.keys.sorted()
        guard states.contains(name) else {
            var lines = [L10n.t("cli.alarm.noLight.error", ["light": name])]
            if let near = CLISpell.nearest(name, in: states) { lines.append(L10n.t("cli.nearest.hint", ["name": near])) }
            lines.append(L10n.t("cli.alarm.lights.hint", ["list": states.joined(separator: " · ")]))
            throw CLIProblem("NO_LIGHT", subject: name, lines)
        }
        return name
    }
    static func priority(_ text: String) throws -> Int {
        guard let n = Int(text), (0...9).contains(n) else { throw CLIProblem("BAD_VALUE", subject: text, [L10n.t("cli.alarm.priority.error")]) }
        return n
    }
    static func presence(_ text: String) throws -> Int {
        ["off", "0", "never"].contains(text.lowercased()) ? 0 : try minutes(text, 1...240)
    }

    static func voicesText(_ voices: [AlarmVoice], order: ReminderVoiceOrderKind) -> String {
        guard !voices.isEmpty else { return L10n.t("cli.alarm.noVoice.status") }
        let list = voices.map { CLIVoices.name($0.path) + ($0.enabled ? "" : " (off)") }.joined(separator: ", ")
        return (voices.count == 1 ? "voice " : "voices ") + list + (voices.filter(\.enabled).count > 1 ? " · order " + order.rawValue : "")
    }

    /// One line: the rule, the days, the use it waits for and its voices.
    package static func summary(_ item: ReminderItem) -> String {
        var parts = [ruleText(item)]
        if !item.rule.isBattery || item.days != ReminderItem.allDays { parts.append(daysText(item.days)) }
        if item.presenceMinutes > 0 { parts.append("only-if-used " + spanText(minutes: item.presenceMinutes)) }
        parts.append(voicesText(item.voices, order: item.order))
        return parts.joined(separator: " · ")
    }
    /// What `summary` leaves out, when it is not the default.
    static func extras(_ item: ReminderItem) -> [String] {
        var parts: [String] = []
        if item.cue != ReminderItem.defaultCue { parts.append("cue " + item.cue) }
        if item.volume != 100 { parts.append("volume \(item.volume)%") }
        if item.priority != 0 { parts.append("priority \(item.priority)") }
        if let light = item.light { parts.append("light " + light) }
        return parts
    }

    // MARK: When it rings

    static func clock(_ date: Date, _ calendar: Calendar) -> String {
        String(format: "%02d:%02d", calendar.component(.hour, from: date), calendar.component(.minute, from: date))
    }
    /// `today 21:00`, `tomorrow 08:00`, `mon 08:00`.
    static func day(_ date: Date, now: Date, _ calendar: Calendar) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        let day = days == 0 ? L10n.t("cli.alarm.today.label") : days == 1 ? L10n.t("cli.alarm.tomorrow.label")
            : weekdayWords[ReminderItem.weekday(date, calendar) - 1]
        return day + " " + clock(date, calendar)
    }
    /// `2h 50m`.
    static func wait(_ seconds: Double) -> String {
        let m = max(1, Int((seconds / 60).rounded(.up)))
        if m < 60 { return "\(m)m" }
        let h = m / 60
        if h < 24 { return m % 60 == 0 ? "\(h)h" : "\(h)h \(m % 60)m" }
        return h % 24 == 0 ? "\(h / 24)d" : "\(h / 24)d \(h % 24)h"
    }
    static func when(_ date: Date, now: Date, _ calendar: Calendar) -> String {
        L10n.t("cli.alarm.when.status", ["day": day(date, now: now, calendar), "wait": wait(date.timeIntervalSince(now))])
    }

    static func next(_ item: ReminderItem, now: Date, _ calendar: Calendar) -> Date? {
        item.enabled ? item.rule.next(item, after: now, calendar, deadline: nil) : nil
    }

    /// Every minute an alarm rings on the clock in the coming week (a timer's depends on when it is started).
    static func minutes(_ item: ReminderItem, now: Date, _ calendar: Calendar) -> [Int] {
        guard item.enabled else { return [] }
        let horizon = now.addingTimeInterval(7 * 86_400), today = calendar.startOfDay(for: now)
        var out: [Int] = []
        for offset in 0...7 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today), let (start, end) = item.window(on: day, calendar) else { continue }
            var slots: [Date] = []
            switch item.rule {
            case .every(let minutes):
                var k = 1.0
                while true {
                    let slot = start.addingTimeInterval(k * Double(minutes) * 60)
                    guard slot <= end, slot <= horizon else { break }
                    slots.append(slot); k += 1
                }
            case .at(let times):
                slots = times.filter { $0 >= item.window.start && $0 <= item.window.end }.compactMap { calendar.date(byAdding: .minute, value: $0, to: day) }
            case .battery, .after: return []
            }
            out += slots.filter { $0 > now && $0 <= horizon }.map { Int($0.timeIntervalSince1970 / 60) }
        }
        return out
    }

    /// The first minute in the coming week another alarm rings with this one (all of them, in the order they play).
    static func together(_ id: String, _ list: [ReminderItem], now: Date, _ calendar: Calendar) -> (minute: Int, ids: [String])? {
        let all = list.map { Set(minutes($0, now: now, calendar)) }
        guard let index = list.firstIndex(where: { $0.id == id }) else { return nil }
        for minute in all[index].sorted() {
            let ringing = list.indices.filter { all[$0].contains(minute) }
            if ringing.count > 1 { return (minute, playOrder(ringing, list).map { list[$0].id }) }
        }
        return nil
    }
    /// Due together, they play higher priority first, then in list order (`Reminders.reminder`).
    static func playOrder(_ indices: [Int], _ list: [ReminderItem]) -> [Int] {
        indices.sorted { list[$0].priority != list[$1].priority ? list[$0].priority > list[$1].priority : $0 < $1 }
    }

    /// A rule its window never lets ring, said plainly.
    static func never(_ item: ReminderItem) -> [String] {
        guard item.enabled else { return [] }
        switch item.rule {
        case .at(let times):
            let outside = times.filter { $0 < item.window.start || $0 > item.window.end }
            guard !outside.isEmpty else { return [] }
            let values: [String: Any] = ["times": outside.map(ReminderItem.clockText).joined(separator: " "), "window": windowText(item.window)]
            return [L10n.t(outside.count == times.count ? "cli.alarm.neverAt.status" : "cli.alarm.outside.status", values)]
        case .every(let minutes) where minutes > item.window.end - item.window.start:
            return [L10n.t("cli.alarm.neverEvery.status", ["every": spanText(minutes: minutes), "window": windowText(item.window)])]
        default: return []
        }
    }

    /// What the App will do with it: when it rings next, with whom, and what never happens.
    static func facts(_ item: ReminderItem, in c: Configuration, now: Date, _ calendar: Calendar) -> [String] {
        var lines: [String] = []
        let list = items(c)
        if !item.enabled { lines.append(L10n.t("cli.alarm.isOff.status", ["command": "dsctl alarm on " + item.id])) }
        else {
            switch item.rule {
            case .battery(let percent, let rearm):
                lines.append(L10n.t("cli.alarm.battery.status", ["percent": percent, "rearm": rearm]))
            case .after(let minutes, _):
                lines.append(L10n.t("cli.alarm.timer.status", ["wait": spanText(minutes: minutes), "command": "dsctl alarm timer " + item.id + " start"]))
            default:
                let never = never(item)
                if let date = next(item, now: now, calendar) {
                    lines.append(L10n.t("cli.alarm.next.status", ["when": when(date, now: now, calendar)]))
                } else if never.isEmpty {
                    lines.append(L10n.t("cli.alarm.notThisWeek.status"))
                }
                lines += never
                if !never.isEmpty { lines.append(L10n.t("cli.alarm.widen.hint", ["command": "dsctl alarm set " + item.id + " window all-day"])) }
            }
        }
        if let (minute, ids) = together(item.id, list, now: now, calendar) {
            let date = Date(timeIntervalSince1970: Double(minute) * 60)
            let names = ids.map { id in id + " " + (list.first { $0.id == id }?.name ?? "") }.joined(separator: ", ")
            lines.append(L10n.t("cli.alarm.together.status", ["when": day(date, now: now, calendar), "list": names,
                                                              "gap": CLIText.number(c.reminders.gapSeconds) + "s"]))
        }
        return lines
    }

    // MARK: Reading

    static func overview(_ c: CLICall) -> CLIReply {
        let config = c.current, list = items(config)
        let volume = CLIText.number(config.parameters.reminderVolume) + "%"
        var lines = [L10n.t("cli.alarm.overview.title", ["count": list.count, "on": list.filter(\.enabled).count, "volume": volume,
                                                          "gap": CLIText.number(config.reminders.gapSeconds) + "s"])]
        if config.reminders.items == nil { lines.append(L10n.t("cli.alarm.builtIn.status")) }
        lines.append("")
        var rows: [[String]] = [], data: [[String: Any]] = []
        let iso = ISO8601DateFormatter()
        for item in list {
            var text = summary(item)
            let next = next(item, now: c.now, c.calendar)
            if let next { text += " · " + L10n.t("cli.alarm.nextShort.status", ["when": day(next, now: c.now, c.calendar)]) }
            if !never(item).isEmpty && next == nil { text += " · " + L10n.t("cli.alarm.neverShort.status") }
            rows.append([item.id, item.name, item.enabled ? "on" : "off", text])
            var value = item.json
            value["next"] = next.map(iso.string(from:)) ?? NSNull()
            data.append(value)
        }
        lines += CLIText.columns(rows, indent: "  ")
        // The first time two alarms ring in the same minute.
        let firsts = list.compactMap { item in together(item.id, list, now: c.now, c.calendar) }.min { $0.minute < $1.minute }
        if let (minute, ids) = firsts {
            let date = Date(timeIntervalSince1970: Double(minute) * 60)
            lines.append("")
            lines.append(L10n.t("cli.alarm.together.status", ["when": day(date, now: c.now, c.calendar), "list": ids.joined(separator: ", "),
                                                              "gap": CLIText.number(config.reminders.gapSeconds) + "s"]))
        }
        lines.append("")
        lines.append(L10n.t("cli.alarm.one.hint", ["command": "dsctl alarm " + (list.first?.id ?? "<id>"),
                                                    "add": "dsctl alarm add at 08:00 --name <name>"]))
        return CLIReply(lines: lines, data: ["alarms": data, "edited": config.reminders.items != nil])
    }

    static func show(_ c: CLICall) throws -> CLIReply {
        let (_, item) = try find(c.rest.first, command: "alarm", in: c.current)
        let config = c.current
        var rows: [[String]] = [
            ["rule", ruleText(item).components(separatedBy: " from ").first ?? ""],
            ["window", wholeDay(item.window) ? "all-day" : windowText(item.window)],
            ["days", daysText(item.days)],
            ["only-if-used", item.presenceMinutes == 0 ? "off · " + L10n.t("cli.alarm.presenceOff.status")
                : spanText(minutes: item.presenceMinutes) + " · " + L10n.t("cli.alarm.presenceOn.status", ["wait": spanText(minutes: item.presenceMinutes)])],
            ["cue", item.cue],
            ["voice", item.voices.isEmpty ? "none" : item.voices.map { CLIVoices.name($0.path) + CLIVoices.length($0.path) + ($0.enabled ? "" : " (off)") }.joined(separator: ", ")],
        ]
        if item.voices.count > 1 { rows.append(["order", item.order.rawValue]) }
        rows += [
            ["volume", "\(item.volume)% · " + L10n.t("cli.alarm.volumeShare.status", ["volume": CLIText.number(config.parameters.reminderVolume) + "%"])],
            ["priority", "\(item.priority)"],
            ["light", item.light ?? "none"],
        ]
        var lines = [L10n.t("cli.alarm.title.status", ["id": item.id, "name": item.name, "state": item.enabled ? "on" : "off"]), ""]
        lines += CLIText.columns(rows, indent: "  ")
        lines.append("")
        lines += facts(item, in: config, now: c.now, c.calendar)
        lines.append(L10n.t("cli.alarm.skips.hint"))
        lines.append(L10n.t("cli.alarm.change.hint", ["command": "dsctl alarm set " + item.id + " <field> <value>", "try": "dsctl try alarm " + item.id]))
        var data = item.json
        if let next = next(item, now: c.now, c.calendar) { data["next"] = ISO8601DateFormatter().string(from: next) }
        return CLIReply(lines: lines, data: data)
    }

    // MARK: Writing

    static func add(_ c: CLICall, _ draft: inout CLIDraft) throws {
        guard !c.rest.isEmpty else { throw CLIProblem.usage("alarm add") }
        let (rule, window) = try rule(c.rest)
        guard let name = c.args.name else {
            throw CLIProblem("USAGE", subject: "alarm add", [L10n.t("cli.alarm.name.error"), CLIHelp.usageLine("alarm add")])
        }
        var list = items(draft.configuration)
        guard list.count < ReminderItem.maxItems else {
            throw CLIProblem("FULL", [L10n.t("cli.alarm.full.error", ["max": ReminderItem.maxItems]), L10n.t("cli.alarm.full.hint")])
        }
        var n = 1
        while list.contains(where: { $0.id == "r\(n)" }) { n += 1 }
        var item = ReminderItem(id: "r\(n)", name: try checkName(name), rule: rule)
        if let window { item.window = window }
        let v = c.args.values
        if let d = v["--days"] { item.days = try days(d) }
        if let word = v["--voice"], word != "none" { item.voices = [AlarmVoice(path: try CLIVoices.path(word))] }
        if let word = v["--cue"] { item.cue = try cue(word, in: draft.configuration) }
        if let word = v["--light"] { item.light = try light(word) }
        if let word = v["--volume"] { item.volume = try percent(word, field: "volume", 0...100) }
        if let word = v["--priority"] { item.priority = try priority(word) }
        if let word = v["--only-if-used"] { item.presenceMinutes = try presence(word) }
        list.append(item)
        try write(list, changed: item.id, &draft)
        draft.notes += facts(item, in: draft.configuration, now: c.now, c.calendar)
        if item.presenceMinutes == 0, !item.rule.isBattery {
            draft.notes.append(L10n.t("cli.alarm.presence.hint", ["command": "dsctl alarm set " + item.id + " only-if-used 15m"]))
        }
        draft.notes.append(L10n.t("cli.alarm.try.hint", ["command": "dsctl try alarm " + item.id]))
    }

    static func set(_ c: CLICall, _ draft: inout CLIDraft) throws {
        let words = c.rest
        guard words.count >= 2 else { throw CLIProblem.usage("alarm set") }
        var list = items(draft.configuration)
        let (index, before) = try find(words[0], command: "alarm set", in: draft.configuration)
        var item = before
        let field = words[1].lowercased(), values = Array(words.dropFirst(2))
        func one() throws -> String {
            guard values.count == 1 else { throw CLIProblem("USAGE", subject: field, [L10n.t("cli.alarm.oneValue.error", ["field": field]), CLIHelp.usageLine("alarm set")]) }
            return values[0]
        }
        if ruleWords.contains(field) {
            let (rule, window) = try rule(Array(words.dropFirst(1)))
            item.rule = rule
            if let window { item.window = window }
        } else {
            guard fields.contains(field) || field == "voices" else {
                var lines = [L10n.t("cli.alarm.field.error", ["field": words[1]])]
                if let near = CLISpell.nearest(field, in: fields + ruleWords) { lines.append(L10n.t("cli.nearest.hint", ["name": near])) }
                lines.append(L10n.t("cli.alarm.fields.hint", ["list": (ruleWords + fields).joined(separator: " · ")]))
                throw CLIProblem("NO_FIELD", subject: words[1], lines)
            }
            guard !values.isEmpty else { throw CLIProblem("USAGE", subject: field, [L10n.t("cli.alarm.value.error", ["field": field]), CLIHelp.usageLine("alarm set")]) }
            switch field {
            case "window": item.window = try window(values)
            case "days": item.days = try days(values.joined(separator: ","))
            case "name": item.name = try checkName(values.joined(separator: " "))
            case "voice", "voices": item.voices = try voices(values, item.voices)
            case "order":
                guard let order = ReminderVoiceOrderKind(rawValue: try one().lowercased()) else {
                    throw CLIProblem("BAD_VALUE", subject: values[0], [L10n.t("cli.alarm.order.error")])
                }
                item.order = order
            case "cue": item.cue = try cue(try one(), in: draft.configuration)
            case "light": item.light = try light(try one())
            case "volume": item.volume = try percent(try one(), field: "volume", 0...100)
            case "priority": item.priority = try priority(try one())
            default: item.presenceMinutes = try presence(try one())
            }
        }
        guard item != before else { throw CLIProblem("UNCHANGED", subject: item.id, [L10n.t("cli.unchanged.status")]) }
        list[index] = item
        try write(list, changed: item.id, &draft)
        draft.notes += facts(item, in: draft.configuration, now: c.now, c.calendar)
    }

    /// `voice 吃药` (only that one), `voice none`, `voice add|remove|on|off 吃药`.
    static func voices(_ words: [String], _ now: [AlarmVoice]) throws -> [AlarmVoice] {
        var list = now
        let verb = words[0].lowercased()
        if words.count == 1, verb == "none" { return [] }
        guard ["add", "remove", "on", "off"].contains(verb) else {
            guard words.count == 1 else { throw CLIProblem("USAGE", subject: "voice", [L10n.t("cli.alarm.oneValue.error", ["field": "voice"]), L10n.t("cli.alarm.voice.hint")]) }
            return [AlarmVoice(path: try CLIVoices.path(words[0]))]
        }
        guard words.count == 2 else { throw CLIProblem("USAGE", subject: "voice", [L10n.t("cli.alarm.oneValue.error", ["field": "voice " + verb]), L10n.t("cli.alarm.voice.hint")]) }
        let path = try CLIVoices.path(words[1])
        let at = list.firstIndex { $0.path == path }
        switch verb {
        case "add":
            guard at == nil else { return list }
            guard list.count < ReminderItem.maxVoices else { throw CLIProblem("FULL", [L10n.t("cli.alarm.voices.full.error", ["max": ReminderItem.maxVoices])]) }
            list.append(AlarmVoice(path: path))
        default:
            guard let at else { throw CLIProblem("NO_VOICE", subject: words[1], [L10n.t("cli.alarm.notItsVoice.error", ["voice": words[1]])]) }
            if verb == "remove" { list.remove(at: at) } else { list[at].enabled = verb == "on" }
        }
        return list
    }

    static func turn(_ c: CLICall, on: Bool, _ draft: inout CLIDraft) throws {
        var list = items(draft.configuration)
        let (index, item) = try find(c.rest.first, command: on ? "alarm on" : "alarm off", in: draft.configuration)
        guard item.enabled != on else { throw CLIProblem("UNCHANGED", subject: item.id, [L10n.t("cli.unchanged.status")]) }
        list[index].enabled = on
        try write(list, changed: item.id, &draft)
        if on { draft.notes += facts(list[index], in: draft.configuration, now: c.now, c.calendar) }
    }

    static func remove(_ c: CLICall, _ draft: inout CLIDraft) throws {
        var list = items(draft.configuration)
        let (index, _) = try find(c.rest.first, command: "alarm remove", in: draft.configuration)
        list.remove(at: index)
        try write(list, changed: nil, &draft)
    }

    // MARK: What only the App does

    static func timer(_ c: CLICall) throws -> CLIReply {
        // `stop` is the App's reset: back to the full time, not running.
        guard c.rest.count == 2, let action = ["start": "start", "pause": "pause", "stop": "reset"][c.rest[1].lowercased()] else { throw CLIProblem.usage("alarm timer") }
        let (_, item) = try find(c.rest[0], command: "alarm timer", in: c.current)
        guard case .after(let minutes, _) = item.rule else {
            throw CLIProblem("NOT_TIMER", subject: item.id, [L10n.t("cli.alarm.notTimer.error", ["id": item.id]),
                                                             L10n.t("cli.alarm.notTimer.hint", ["command": "dsctl alarm set " + item.id + " after 25m"])])
        }
        guard item.enabled else {
            throw CLIProblem("OFF", subject: item.id, [L10n.t("cli.alarm.timerOff.error", ["id": item.id]), L10n.t("cli.alarm.timerOff.hint", ["command": "dsctl alarm on " + item.id])])
        }
        let service = try c.service(CLIAlarmService.self, for: L10n.t("cli.alarm.timer.label"))
        guard let left = service.alarmTimer(item.id, action) else {
            throw CLIProblem("NOT_LOADED", subject: item.id, [L10n.t("cli.alarm.notLoaded.error", ["id": item.id]), L10n.t("cli.busy.hint")])
        }
        let line: String
        switch action {
        case "start": line = L10n.t("cli.alarm.timerStarted.status", ["id": item.id, "name": item.name, "when": when(c.now.addingTimeInterval(left), now: c.now, c.calendar)])
        case "pause": line = L10n.t("cli.alarm.timerPaused.status", ["id": item.id, "name": item.name, "left": wait(left), "command": "dsctl alarm timer " + item.id + " start"])
        default: line = L10n.t("cli.alarm.timerStopped.status", ["id": item.id, "name": item.name, "wait": spanText(minutes: minutes), "command": "dsctl alarm timer " + item.id + " start"])
        }
        return CLIReply(lines: [line], data: ["id": item.id, "action": c.rest[1].lowercased(), "left": left])
    }

    static func tryAlarm(_ c: CLICall) throws -> CLIReply {
        let (_, item) = try find(c.rest.first, command: "try alarm", in: c.current)
        let voice = try c.args.values["--voice"].map { try CLIVoices.path($0) }
        if let voice, !item.voices.contains(where: { $0.path == voice }) {
            throw CLIProblem("NO_VOICE", subject: c.args.values["--voice"], [L10n.t("cli.alarm.notItsVoice.error", ["voice": CLIVoices.name(voice)]),
                L10n.t("cli.alarm.notItsVoice.hint", ["command": "dsctl alarm set " + item.id + " voice add " + CLISpell.quoted(CLIVoices.name(voice)),
                                                      "try": "dsctl try voice " + CLISpell.quoted(CLIVoices.name(voice))])])
        }
        let service = try c.service(CLIAlarmService.self, for: L10n.t("cli.alarm.try.label"))
        guard service.tryAlarm(item.id, voice: voice) else {
            throw CLIProblem("NOT_PLAYED", subject: item.id, [L10n.t("cli.alarm.notPlayed.error", ["id": item.id]), L10n.t("cli.feel.try.notPlayed.hint")])
        }
        let on = item.voices.filter(\.enabled)
        var parts = ["cue " + item.cue]
        if let voice { parts.append("voice " + CLIVoices.name(voice)) }
        else if on.count == 1 { parts.append("voice " + CLIVoices.name(on[0].path)) }
        else if on.count > 1 { parts.append(L10n.t("cli.alarm.nextVoice.status", ["order": item.order.rawValue])) }
        if let light = item.light { parts.append("light " + light) }
        return CLIReply(lines: [L10n.t("cli.alarm.played.status", ["id": item.id, "name": item.name, "what": parts.joined(separator: " · ")]),
                                L10n.t("cli.alarm.tried.hint")],
                        data: ["id": item.id, "played": true, "saved": false])
    }

    // MARK: Changes

    /// `Added alarm r6 吃药: …`, `alarm r6 吃药: days every-day → weekdays`, `Removed alarm r6 吃药`.
    package static let describer = CLIChanges.Describer(claims: { path in
        path.count >= 2 && path[0] == "reminders" && path[1] == "items"
    }, lines: { _, a, b in
        let x = items(a), y = items(b)
        var out: [String] = []
        for item in y where !x.contains(where: { $0.id == item.id }) {
            out.append(L10n.t("cli.alarm.addedLine.status", ["id": item.id, "name": item.name, "summary": ([summary(item)] + extras(item)).joined(separator: " · ")]))
        }
        for old in x {
            guard let new = y.first(where: { $0.id == old.id }) else {
                out.append(L10n.t("cli.alarm.removedLine.status", ["id": old.id, "name": old.name])); continue
            }
            let parts = changes(old, new)
            if !parts.isEmpty { out.append(L10n.t("cli.alarm.changedLine.status", ["id": new.id, "name": new.name, "list": parts.joined(separator: "; ")])) }
        }
        return out
    })

    /// Each field that moved, before → after.
    static func changes(_ a: ReminderItem, _ b: ReminderItem) -> [String] {
        var out: [String] = []
        if a.enabled != b.enabled { out.append((a.enabled ? "on" : "off") + " → " + (b.enabled ? "on" : "off")) }
        func part(_ name: String, _ x: String, _ y: String) { if x != y { out.append(name + " " + x + " → " + y) } }
        part("name", a.name, b.name)
        if a.rule != b.rule || a.window != b.window { out.append(ruleText(a) + " → " + ruleText(b)) }
        part("days", daysText(a.days), daysText(b.days))
        part("only-if-used", a.presenceMinutes == 0 ? "off" : spanText(minutes: a.presenceMinutes), b.presenceMinutes == 0 ? "off" : spanText(minutes: b.presenceMinutes))
        if a.voices != b.voices { out.append(voicesText(a.voices, order: a.order) + " → " + voicesText(b.voices, order: b.order)) }
        else { part("order", a.order.rawValue, b.order.rawValue) }
        part("cue", a.cue, b.cue)
        part("volume", "\(a.volume)%", "\(b.volume)%")
        part("priority", "\(a.priority)", "\(b.priority)")
        part("light", a.light ?? "none", b.light ?? "none")
        return out
    }
}
