import Foundation

/// CFG-CORE · 提醒 (REMIND): the stand / water reminders, the workday they run in and the reminder voice's volume.
///
/// CFG-REMIND: these four `parameters` (stand, water, workday start, workday end) now only build the default list. A file
/// without `reminders.items` runs the four built-in reminders made from them, exactly as before; once the page edits the
/// list, `reminders.items` is written whole and these are no longer read (they stay valid, so old files still load).
/// 「提醒音量」 stays the master volume.
extension Configuration {
    @PerLanguage package static var reminderParameters: [ParameterSpec] = [
        .number("standReminderMinutes", L10n.t("app.config.reminders.standReminderMinutes.label"), 30, 0...120, choices: [0, 30, 45, 60, 90, 120], globalOnly: true),
        .number("waterReminderMinutes", L10n.t("app.config.reminders.waterReminderMinutes.label"), 60, 0...120, choices: [0, 30, 45, 60, 90, 120], globalOnly: true),
        .number("workdayStart", L10n.t("app.config.reminders.workdayStart.label"), 540, 360...720, choices: Array(stride(from: 360, through: 720, by: 30)), globalOnly: true),
        .number("workdayEnd", L10n.t("app.config.reminders.workdayEnd.label"), 1020, 900...1380, choices: Array(stride(from: 900, through: 1380, by: 30)), globalOnly: true),
        .number("reminderVolume", L10n.t("app.config.reminders.reminderVolume.label"), 100, 0...100, globalOnly: true),
    ]
}

extension Configuration.Parameters {
    /// TSK-REMIND-2: 「起身」 / 「喝水」 every this many minutes on the clock, from the workday's start; 0 is off.
    package var standReminderMinutes: Double { numbers["standReminderMinutes"]! }
    package var waterReminderMinutes: Double { numbers["waterReminderMinutes"]! }
    /// TSK-REMIND-2: the workday, in minutes after midnight (default 9:00–17:00).
    package var workdayStart: Int { Int(numbers["workdayStart"]!) }
    package var workdayEnd: Int { Int(numbers["workdayEnd"]!) }
    /// TSK-REMIND-2: the reminder voice's loudness in percent; 0 leaves only the voice-coil cue.
    package var reminderVolume: Double { numbers["reminderVolume"]! }
}

// MARK: - CFG-REMIND: the `reminders` block

/// When a reminder is due. Each kind is one case here, one entry in `kinds` (its JSON key, how it is read and written)
/// and its branches in `ReminderRules.swift`; the scheduler in `Reminders.swift` never names a kind.
package enum ReminderRule: Equatable {
    /// Every N minutes from the start of the item's window, up to and including its end (the start itself is not a slot).
    case every(minutes: Int)
    /// At these times of day (minutes after midnight), inside the window.
    case at([Int])
    /// N minutes after 「开始」 on the page (a timer, e.g. a pomodoro); again and again when `repeats`.
    case after(minutes: Int, repeats: Bool)
    /// When the battery falls to N % or below; armed again on charging or at `rearm` %.
    case battery(percent: Int, rearm: Int)

    package struct Kind {
        package let key: String
        package let parse: ([String: Configuration.JSON], String) throws -> ReminderRule
    }
    package static let kinds: [Kind] = [
        .init(key: "every") { fields, path in
            _ = try Configuration.object(.object(fields), path, keys: ["every"])
            return .every(minutes: Int(try Configuration.number(fields["every"]!, path + ".every", 1...1440, integer: true)))
        },
        .init(key: "at") { fields, path in
            _ = try Configuration.object(.object(fields), path, keys: ["at"])
            guard case .array(let times) = fields["at"]!, (1...12).contains(times.count) else { throw Configuration.Invalid(path + ".at", L10n.t("app.config.reminders.at.count.error")) }
            let minutes = try times.enumerated().map { try ReminderItem.clock($1, path + ".at[\($0)]", allowEnd: false) }
            guard Set(minutes).count == minutes.count else { throw Configuration.Invalid(path + ".at", L10n.t("app.config.reminders.at.duplicate.error")) }
            return .at(minutes.sorted())
        },
        .init(key: "after") { fields, path in
            _ = try Configuration.object(.object(fields), path, keys: ["after", "repeat"])
            return .after(minutes: Int(try Configuration.number(fields["after"]!, path + ".after", 1...600, integer: true)),
                          repeats: try fields["repeat"].map { try Configuration.bool($0, path + ".repeat") } ?? false)
        },
        .init(key: "battery") { fields, path in
            _ = try Configuration.object(.object(fields), path, keys: ["battery", "rearm"])
            let percent = Int(try Configuration.number(fields["battery"]!, path + ".battery", 1...99, integer: true))
            let rearm = Int(try Configuration.number(fields["rearm"] ?? .number(String(min(100, percent + 10))), path + ".rearm", 2...100, integer: true))
            guard rearm > percent else { throw Configuration.Invalid(path + ".rearm", L10n.t("app.config.reminders.battery.rearm.error")) }
            return .battery(percent: percent, rearm: rearm)
        },
    ]
    package static func parse(_ value: Configuration.JSON, _ path: String) throws -> ReminderRule {
        guard let fields = value.fields else { throw Configuration.Invalid(path, L10n.t("app.config.reminders.rule.shape.error")) }
        let matching = kinds.filter { fields[$0.key] != nil }
        guard matching.count == 1 else { throw Configuration.Invalid(path, L10n.t("app.config.reminders.rule.kind.error", ["kinds": kinds.map(\.key).joined(separator: " / ")])) }
        return try matching[0].parse(fields, path)
    }
    package var json: [String: Any] {
        switch self {
        case .every(let minutes): return ["every": minutes]
        case .at(let times): return ["at": times.map(ReminderItem.clockText)]
        case .after(let minutes, let repeats): return repeats ? ["after": minutes, "repeat": true] : ["after": minutes]
        case .battery(let percent, let rearm): return ["battery": percent, "rearm": rearm]
        }
    }
}

/// One of an alarm's voices: `builtin:<name>` or an `assets/…` voice (≤ 20 s), switched on or off without deleting it.
package struct AlarmVoice: Equatable {
    package var path: String
    package var enabled = true
    package init(path: String, enabled: Bool = true) { self.path = path; self.enabled = enabled }
}

/// In which order an alarm's voices take turns (maintainer 2026-11-24: 「乱序或者轮播」, so each time can be different).
package enum ReminderVoiceOrderKind: String, CaseIterable {
    /// Every enabled voice once, in a random order, before any repeats; a round never opens with the one just played.
    case shuffle
    /// In list order, round and round.
    case rotate
}

/// One reminder in the list (design 4.7).
package struct ReminderItem: Equatable {
    package static let allDays: Set<Int> = Set(1...7)
    package static let maxItems = 32
    /// The clips shipped with the App (`assets/reminders/<language>/<name>.wav`), named `builtin:<name>`.
    package static let builtinVoices = ReminderKind.allCases.map(\.rawValue)
    /// New items' cue (`ReminderNames.swift`).
    package static let defaultCue = "reminder-custom"
    /// Voices one alarm may hold.
    package static let maxVoices = 16

    package var id: String
    package var name: String
    package var enabled = true
    package var rule: ReminderRule
    /// ISO weekdays, 1 = Monday.
    package var days = allDays
    /// Minutes after midnight; `end` may be 1440 (24:00).
    package var window = (start: 0, end: 1440)
    /// The controller must have been used this many minutes before the reminder, or it is skipped; 0 does not ask.
    package var presenceMinutes = 0
    package var cue = defaultCue
    /// What it may say, one at a time in `order`; none enabled: the cue only. The file's old single `voice` reads as one.
    package var voices: [AlarmVoice] = []
    package var order = ReminderVoiceOrderKind.shuffle
    /// 0–100, times 「提醒音量」.
    package var volume = 100
    /// 0–9, higher plays first; equal ones by list order.
    package var priority = 0
    /// A light state name. CFG-REMIND stores and checks it; showing it is CFG-LIGHT's.
    package var light: String?

    package static func == (a: Self, b: Self) -> Bool {
        a.id == b.id && a.name == b.name && a.enabled == b.enabled && a.rule == b.rule && a.days == b.days && a.window == b.window
            && a.presenceMinutes == b.presenceMinutes && a.cue == b.cue && a.voices == b.voices && a.order == b.order && a.volume == b.volume
            && a.priority == b.priority && a.light == b.light
    }

    /// The list a file without `reminders.items` runs: the four reminders of TSK-REMIND-2, from the old parameters.
    package static func legacy(stand: Double, water: Double, workday: (start: Int, end: Int)) -> [ReminderItem] {
        func clock(_ id: String, _ name: String, _ minutes: Double) -> ReminderItem {
            // 0 used to mean off; the rule needs at least one minute, so an off item keeps a placeholder interval.
            ReminderItem(id: id, name: name, enabled: minutes > 0, rule: .every(minutes: max(1, Int(minutes))), window: workday,
                         presenceMinutes: 15, cue: "reminder-" + id, voices: [.init(path: "builtin:" + id)])
        }
        func battery(_ kind: ReminderKind, _ percent: Int, _ priority: Int) -> ReminderItem {
            ReminderItem(id: kind.rawValue, name: kind.label, rule: .battery(percent: percent, rearm: BatteryWatch.rearm),
                         cue: "reminder-" + kind.rawValue, voices: [.init(path: "builtin:" + kind.rawValue)], priority: priority)
        }
        return [clock("stand", L10n.t("app.config.reminders.stand.label"), stand), clock("water", L10n.t("app.config.reminders.water.label"), water),
                battery(.batteryLow, BatteryWatch.low, 8), battery(.batteryCritical, BatteryWatch.critical, 9)]
    }
    package static func legacy(_ parameters: Configuration.Parameters) -> [ReminderItem] {
        legacy(stand: parameters.standReminderMinutes, water: parameters.waterReminderMinutes,
               workday: (parameters.workdayStart, parameters.workdayEnd))
    }

    package static func clockText(_ minutes: Int) -> String { String(format: "%02d:%02d", minutes / 60, minutes % 60) }
    package static func clock(_ value: Configuration.JSON, _ path: String, allowEnd: Bool) throws -> Int {
        guard let text = value.text, text.range(of: #"^\d\d:\d\d$"#, options: .regularExpression) != nil,
              let h = Int(text.prefix(2)), let m = Int(text.suffix(2)), m < 60, h < 24 || allowEnd && h == 24 && m == 0 else {
            throw Configuration.Invalid(path, L10n.t("app.config.reminders.clock.error", ["last": allowEnd ? "24:00" : "23:59"]))
        }
        return h * 60 + m
    }

    package static let keys: Set<String> = ["id", "name", "enabled", "rule", "days", "window", "presenceMinutes", "cue", "voice", "voices", "order", "volume", "priority", "light"]
    package static func parse(_ value: Configuration.JSON, _ path: String, assets: Assets = .shared) throws -> ReminderItem {
        let f = try Configuration.object(value, path, keys: keys)
        for key in ["id", "name", "rule"] where f[key] == nil { throw Configuration.Invalid(path + "." + key, L10n.t("app.config.reminders.item.missing.error")) }
        let id = try Configuration.text(f["id"]!, path + ".id", matching: #"^[a-z0-9][a-z0-9-]{0,31}$"#, maxLength: 32)
        let name = try Configuration.text(f["name"]!, path + ".name", matching: #"^[^\x00-\x1f]{1,40}$"#, maxLength: 40)
        var item = ReminderItem(id: id, name: L10n.restored(name), rule: try ReminderRule.parse(f["rule"]!, path + ".rule"))
        if let v = f["enabled"] { item.enabled = try Configuration.bool(v, path + ".enabled") }
        if let v = f["days"] {
            guard case .array(let list) = v, (1...7).contains(list.count) else { throw Configuration.Invalid(path + ".days", L10n.t("app.config.reminders.days.count.error")) }
            let days = try list.enumerated().map { Int(try Configuration.number($1, path + ".days[\($0)]", 1...7, integer: true)) }
            guard Set(days).count == days.count else { throw Configuration.Invalid(path + ".days", L10n.t("app.config.reminders.days.duplicate.error")) }
            item.days = Set(days)
        }
        if let v = f["window"] {
            let w = try Configuration.object(v, path + ".window", keys: ["start", "end"])
            guard let s = w["start"], let e = w["end"] else { throw Configuration.Invalid(path + ".window", L10n.t("app.config.reminders.window.shape.error")) }
            item.window = (try clock(s, path + ".window.start", allowEnd: false), try clock(e, path + ".window.end", allowEnd: true))
            guard item.window.start < item.window.end else { throw Configuration.Invalid(path + ".window.end", L10n.t("app.config.reminders.window.order.error")) }
        }
        if let v = f["presenceMinutes"] { item.presenceMinutes = Int(try Configuration.number(v, path + ".presenceMinutes", 0...240, integer: true)) }
        if let v = f["cue"] { item.cue = try Configuration.cueName(v, path + ".cue") }
        if f["voice"] != nil && f["voices"] != nil { throw Configuration.Invalid(path + ".voice", L10n.t("app.config.reminders.voice.both.error")) }
        // The single `voice` of the first list (CFG-REMIND) reads as a list of one.
        if let v = f["voice"], case .null = v {} else if let v = f["voice"] {
            item.voices = [.init(path: try voicePath(v, path + ".voice", assets: assets))]
        }
        if let v = f["voices"] {
            guard case .array(let list) = v, list.count <= maxVoices else { throw Configuration.Invalid(path + ".voices", L10n.t("app.config.reminders.voices.shape.error", ["maxVoices": maxVoices])) }
            item.voices = try list.enumerated().map { index, entry in
                let at = path + ".voices[\(index)]"
                let e = try Configuration.object(entry, at, keys: ["path", "enabled"])
                guard let p = e["path"] else { throw Configuration.Invalid(at + ".path", L10n.t("app.config.reminders.item.missing.error")) }
                return AlarmVoice(path: try voicePath(p, at + ".path", assets: assets),
                                     enabled: try e["enabled"].map { try Configuration.bool($0, at + ".enabled") } ?? true)
            }
            guard Set(item.voices.map(\.path)).count == item.voices.count else { throw Configuration.Invalid(path + ".voices", L10n.t("app.config.reminders.voices.duplicate.error")) }
        }
        if let v = f["order"] {
            guard let text = v.text, let order = ReminderVoiceOrderKind(rawValue: text) else {
                throw Configuration.Invalid(path + ".order", L10n.t("app.config.reminders.order.error"))
            }
            item.order = order
        }
        if let v = f["volume"] { item.volume = Int(try Configuration.number(v, path + ".volume", 0...100, integer: true)) }
        if let v = f["priority"] { item.priority = Int(try Configuration.number(v, path + ".priority", 0...9, integer: true)) }
        if let v = f["light"], case .null = v {} else if let v = f["light"] {
            guard let name = v.text, ConfigNames.shipped.lightStates[name] != nil else { throw Configuration.Invalid(path + ".light", L10n.t("app.config.reminders.light.error")) }
            item.light = name
        }
        return item
    }

    package static func voicePath(_ value: Configuration.JSON, _ path: String, assets: Assets) throws -> String {
        guard let text = value.text else { throw Configuration.Invalid(path, L10n.t("app.config.reminders.voice.path.error")) }
        guard text.hasPrefix("builtin:") else { return try Configuration.asset(value, path, .voice, in: assets) }
        guard builtinVoices.contains(String(text.dropFirst(8))) else { throw Configuration.Invalid(path, L10n.t("app.config.reminders.voice.builtin.error")) }
        return text
    }

    /// Every field, so the page always sees whole items.
    package var json: [String: Any] {
        var value: [String: Any] = ["id": id, "name": name, "enabled": enabled, "rule": rule.json, "days": days.sorted(),
                                    "window": ["start": Self.clockText(window.start), "end": Self.clockText(window.end)],
                                    "presenceMinutes": presenceMinutes, "cue": cue, "volume": volume, "priority": priority,
                                    "voices": voices.map { ["path": $0.path, "enabled": $0.enabled] }, "order": order.rawValue]
        value["light"] = light ?? NSNull()
        return value
    }
    package init(id: String, name: String, enabled: Bool = true, rule: ReminderRule, days: Set<Int> = allDays, window: (start: Int, end: Int) = (start: 0, end: 1440), presenceMinutes: Int = 0, cue: String = defaultCue, voices: [AlarmVoice] = [], order: ReminderVoiceOrderKind = ReminderVoiceOrderKind.shuffle, volume: Int = 100, priority: Int = 0, light: String? = nil) { self.id = id; self.name = name; self.enabled = enabled; self.rule = rule; self.days = days; self.window = window; self.presenceMinutes = presenceMinutes; self.cue = cue; self.voices = voices; self.order = order; self.volume = volume; self.priority = priority; self.light = light }
}

extension Configuration {
    /// `reminders`: the list (absent: the built-in four from the old parameters) and the pauses between what plays.
    package struct ReminderSettings: ConfigurationBlock {
        package static let key = "reminders"
        /// Seconds between two reminders (was `ReminderService.gap`).
        package var gapSeconds = 3.0
        /// Seconds between a reminder's cue and its voice (was `ReminderService.lead`).
        package var leadSeconds = 0.15
        /// nil: never edited, the built-in four (`ReminderItem.legacy`).
        package var items: [ReminderItem]?
        package init() {}
        @PerLanguage package static var fields: [ConfigurationField<Self>] = [
            .number("gapSeconds", L10n.t("app.config.reminders.gapSeconds.label"), \.gapSeconds, 0...60, step: 0.5),
            .number("leadSeconds", L10n.t("app.config.reminders.leadSeconds.label"), \.leadSeconds, 0...2, step: 0.05),
            .init(name: "items", label: L10n.t("app.config.reminders.items.label"), parse: { block, value, path in
                guard case .array(let list) = value, list.count <= ReminderItem.maxItems else {
                    throw Invalid(path, L10n.t("app.config.reminders.items.shape.error", ["maxItems": ReminderItem.maxItems]))
                }
                let items = try list.enumerated().map { try ReminderItem.parse($1, path + "[\($0)]") }
                var seen = Set<String>()
                for (index, item) in items.enumerated() where !seen.insert(item.id).inserted { throw Invalid(path + "[\(index)].id", L10n.t("app.config.reminders.items.duplicateId.error")) }
                block.items = items
            }, write: { $0.items.map { $0.map(\.json) } }, equal: { $0.items == $1.items },
                  setting: ["kind": "reminderList", "min": NSNull(), "max": NSNull()]),
        ]
    }

    /// The list in effect: the file's, or the four built from the old parameters.
    package var reminderItems: [ReminderItem] { reminders.items ?? ReminderItem.legacy(parameters) }
}
