import Foundation

public struct ConversionError: Error, CustomStringConvertible {
    public let description: String
    public init(_ description: String) { self.description = description }
}

public struct ConversionOptions {
    public var gain: Double
    public var sharpnessPower: Double
    public var sampleMS: Int
    public var transientMS: Int
    public var maxDurationMS: Int
    public init(gain: Double = 1.5, sharpnessPower: Double = 1, sampleMS: Int = 20,
                transientMS: Int = 30, maxDurationMS: Int = 5000) {
        self.gain = gain; self.sharpnessPower = sharpnessPower; self.sampleMS = sampleMS
        self.transientMS = transientMS; self.maxDurationMS = maxDurationMS
    }
    func validate() throws {
        guard gain.isFinite, (0...2).contains(gain) else { throw ConversionError("--gain 必须为0…2的有限数") }
        guard sharpnessPower.isFinite, (0.25...4).contains(sharpnessPower) else {
            throw ConversionError("--sharpness-power 必须为0.25…4的有限数")
        }
        guard sampleMS >= 10 else { throw ConversionError("--sample-ms 必须为≥10的整数") }
        guard transientMS > 0, maxDurationMS > 0 else {
            throw ConversionError("--transient-ms / --max-duration-ms 必须为正整数")
        }
    }
}

public struct MotorPulse: Encodable, Equatable {
    public let atMS: Int
    public var durationMS: Int
    public let strong: Int
    public let weak: Int
}

public struct ConversionReport {
    public internal(set) var totalEvents = 0
    public internal(set) var hapticEvents = 0
    public internal(set) var ignoredEvents = 0
    public internal(set) var controls = 0
    public internal(set) var clampedValues = 0
    public internal(set) var saturatedSamples = 0
    public internal(set) var roundedTimes = 0
    public internal(set) var zeroDurationEvents = 0
    public internal(set) var ignored: [String] = []
    public internal(set) var durationMS: Double = 0
    public internal(set) var pulseCount = 0
    public internal(set) var lastOutputMS = 0
    public internal(set) var peakStrong = 0
    public internal(set) var peakWeak = 0
    public internal(set) var emptyReason: String?
    public var text: String {
        var lines = ["事件 \(totalEvents)，触觉 \(hapticEvents)，忽略事件 \(ignoredEvents)，动态控制 \(controls)",
            "素材时长 \(durationMS)ms，输出终点 \(lastOutputMS)ms，输出脉冲 \(pulseCount)，峰值 strong=\(peakStrong) weak=\(peakWeak)",
            "输入截断 \(clampedValues)，映射饱和评估 \(saturatedSamples)，时间舍入/延展 \(roundedTimes)，零时长跳过 \(zeroDurationEvents)"]
        if let reason = emptyReason { lines.append("空输出：\(reason)") }
        if !ignored.isEmpty { lines += ["忽略内容："] + ignored.map { "  " + $0 } }
        return lines.joined(separator: "\n") + "\n"
    }
}

public struct ConversionResult {
    public let json: Data
    public let pulses: [MotorPulse]
    public let report: ConversionReport
    public var preview: String {
        guard !pulses.isEmpty else { return "时间线：无有效马达脉冲\n" }
        func bar(_ value: Int) -> String { String(repeating: "#", count: (value * 24 + 254) / 255) }
        return "时间线（ms；strong左/weak右）：\n" + pulses.map {
            "\($0.atMS)…\($0.atMS + $0.durationMS) strong \($0.strong) \(bar($0.strong)) | weak \($0.weak) \(bar($0.weak))"
        }.joined(separator: "\n") + "\n"
    }
}

public enum AHAPConverter {
    public static func convert(_ data: Data, name: String, feel: String, purpose: String,
                               options: ConversionOptions = .init()) throws -> ConversionResult {
        try options.validate()
        for (key, value) in [("name", name), ("feel", feel), ("purpose", purpose)] {
            guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ConversionError("\(key) 不得为空")
            }
        }
        var syntax = JSONSyntax(data)
        let node = try syntax.parse()
        var parser = AHAPParser(options: options)
        let pattern = try parser.parse(node)
        var report = parser.report
        let pulses = try render(pattern, options: options, report: &report)
        report.pulseCount = pulses.count
        report.lastOutputMS = pulses.last.map { $0.atMS + $0.durationMS } ?? 0
        report.peakStrong = pulses.map(\.strong).max() ?? 0
        report.peakWeak = pulses.map(\.weak).max() ?? 0
        if pulses.isEmpty {
            report.emptyReason = pattern.events.isEmpty ? "非空Pattern仅有忽略内容或零时长事件" : "所有采样片均为静音"
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let json = try encoder.encode([OutputPreset(name: name, feel: feel, purpose: purpose, pulses: pulses)]) + Data([10])
        return ConversionResult(json: json, pulses: pulses, report: report)
    }
}

private struct OutputPreset: Encodable {
    let name: String, feel: String, purpose: String
    let pulses: [MotorPulse]
    enum CodingKeys: String, CodingKey { case name, feel, purpose, trigger, pulses }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name); try c.encode(feel, forKey: .feel)
        try c.encode(purpose, forKey: .purpose); try c.encodeNil(forKey: .trigger)
        try c.encode(pulses, forKey: .pulses)
    }
}
