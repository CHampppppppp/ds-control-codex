import Foundation

// Preserve duplicate keys until the semantic layer knows whether the content is recognized.
indirect enum JSONNode {
    case object([(String, JSONNode)]), array([JSONNode]), string(String), number(String), bool, null
}

struct JSONSyntax {
    private let bytes: [UInt8]
    private var offset = 0
    init(_ data: Data) { bytes = Array(data) }
    mutating func parse() throws -> JSONNode {
        let node = try value(depth: 0)
        space()
        guard offset == bytes.count else { throw error("末尾有多余内容") }
        return node
    }
    private func error(_ message: String) -> ConversionError { ConversionError("JSON 字节\(offset)：\(message)") }
    private mutating func space() {
        while offset < bytes.count && [9,10,13,32].contains(bytes[offset]) { offset += 1 }
    }
    private mutating func take(_ byte: UInt8) -> Bool {
        space()
        guard offset < bytes.count, bytes[offset] == byte else { return false }
        offset += 1; return true
    }
    private mutating func string() throws -> String {
        space(); let start = offset
        guard offset < bytes.count, bytes[offset] == 34 else { throw error("需要字符串键或值") }
        offset += 1
        while offset < bytes.count {
            let byte = bytes[offset]; offset += 1
            if byte == 92 {
                guard offset < bytes.count else { throw error("字符串转义未结束") }
                offset += 1
            } else if byte == 34 {
                do { return try JSONDecoder().decode(String.self, from: Data(bytes[start..<offset])) }
                catch { throw self.error("字符串或转义损坏") }
            }
        }
        throw error("字符串未结束")
    }
    private mutating func value(depth: Int) throws -> JSONNode {
        space()
        guard depth < 512 else { throw error("嵌套过深") }
        guard offset < bytes.count else { throw error("缺少值") }
        let byte = bytes[offset]
        if byte == 34 { return .string(try string()) }
        if byte == 123 {
            offset += 1
            var entries: [(String, JSONNode)] = []
            if take(125) { return .object(entries) }
            while true {
                let key = try string()
                guard take(58) else { throw error("键后缺少冒号") }
                entries.append((key, try value(depth: depth + 1)))
                if take(125) { return .object(entries) }
                guard take(44) else { throw error("对象缺少逗号或结束符") }
                if take(125) { return .object(entries) } // Only extra grammar: a trailing comma.
            }
        }
        if byte == 91 {
            offset += 1
            var entries: [JSONNode] = []
            if take(93) { return .array(entries) }
            while true {
                entries.append(try value(depth: depth + 1))
                if take(93) { return .array(entries) }
                guard take(44) else { throw error("数组缺少逗号或结束符") }
                if take(93) { return .array(entries) }
            }
        }
        for (literal, node) in [("true", JSONNode.bool), ("false", .bool), ("null", .null)] {
            let token = Array(literal.utf8)
            if bytes[offset...].starts(with: token) { offset += token.count; return node }
        }
        let start = offset
        if byte == 45 { offset += 1 }
        guard offset < bytes.count else { throw error("数字损坏") }
        if bytes[offset] == 48 { offset += 1 }
        else {
            guard (49...57).contains(bytes[offset]) else { throw error("需要JSON值；NaN/无穷不是合法JSON数字") }
            while offset < bytes.count && (48...57).contains(bytes[offset]) { offset += 1 }
        }
        if offset < bytes.count && bytes[offset] == 46 {
            offset += 1; let digits = offset
            while offset < bytes.count && (48...57).contains(bytes[offset]) { offset += 1 }
            guard offset > digits else { throw error("小数缺少数字") }
        }
        if offset < bytes.count && [69,101].contains(bytes[offset]) {
            offset += 1
            if offset < bytes.count && [43,45].contains(bytes[offset]) { offset += 1 }
            let digits = offset
            while offset < bytes.count && (48...57).contains(bytes[offset]) { offset += 1 }
            guard offset > digits else { throw error("指数缺少数字") }
        }
        return .number(String(decoding: bytes[start..<offset], as: UTF8.self))
    }
}

struct AHAPParser {
    let options: ConversionOptions
    var report = ConversionReport()

    mutating func parse(_ node: JSONNode) throws -> HapticPattern {
        let root = try fields(node, known: ["Pattern","Version"], path: "$")
        _ = try number(root["Version"], default: 1, path: "$.Version")
        let entries = try array(root["Pattern"] ?? .array([]), path: "$.Pattern")
        guard !entries.isEmpty else { throw ConversionError("$.Pattern 不得为空或缺失") }
        var pattern = HapticPattern()
        for (index, item) in entries.enumerated() {
            let path = "$.Pattern[\(index)]"
            let entry = try fields(item, known: ["Event","Parameter","ParameterCurve"], path: path)
            // A pattern element represents exactly one recognized payload; unknown-only entries are ignored.
            guard entry.count <= 1 else { throw ConversionError("\(path) 同时含多种条目，无法确定语义") }
            if let event = entry["Event"] { try readEvent(event, path: path + ".Event", pattern: &pattern) }
            if let control = entry["Parameter"] {
                try readControl(control, curve: false, order: index, path: path + ".Parameter", pattern: &pattern)
            }
            if let control = entry["ParameterCurve"] {
                try readControl(control, curve: true, order: index, path: path + ".ParameterCurve", pattern: &pattern)
            }
            if entry.isEmpty { report.ignored.append(path + "：无已识别条目") }
        }
        return pattern
    }

    private mutating func fields(_ node: JSONNode, known: Set<String>, path: String,
                                 reportUnknown: Bool = true) throws -> [String: JSONNode] {
        guard case let .object(entries) = node else { throw ConversionError("\(path) 必须为对象") }
        var result: [String: JSONNode] = [:]
        for (key, value) in entries {
            if known.contains(key) {
                guard result[key] == nil else { throw ConversionError("\(path).\(key) 已识别键重复") }
                result[key] = value
            } else if reportUnknown { report.ignored.append("\(path).\(key)：未知或不支持的内容") }
        }
        return result
    }
    private func array(_ node: JSONNode, path: String) throws -> [JSONNode] {
        guard case let .array(values) = node else { throw ConversionError("\(path) 必须为数组") }
        return values
    }
    private func string(_ node: JSONNode?, path: String) throws -> String {
        guard let node else { return "" }
        guard case let .string(value) = node else { throw ConversionError("\(path) 必须为字符串") }
        return value
    }
    private func discriminator(_ node: JSONNode, key: String, supported: Set<String>, path: String) throws -> String {
        guard case let .object(entries) = node else { throw ConversionError("\(path) 必须为对象") }
        let ids = try entries.filter { $0.0 == key }.map { try string($0.1, path: path + "." + key) }
        // A recognized payload cannot be hidden by appending an unknown discriminator.
        // For entirely unknown payloads, internal duplicate keys have no semantic meaning.
        return ids.first(where: supported.contains) ?? ids.last ?? ""
    }
    private func number(_ node: JSONNode?, default fallback: Double, path: String) throws -> Double {
        guard let node else { return fallback }
        guard case let .number(text) = node else { throw ConversionError("\(path) 必须为有限数值") }
        guard let value = Double(text), value.isFinite else { throw ConversionError("\(path) 数值必须有限") }
        return value
    }
    private func nonnegative(_ value: Double, path: String) throws -> Double {
        guard value.isFinite, value >= 0 else { throw ConversionError("\(path) 必须为非负有限时间") }
        return value
    }
    private func decimal(_ value: Double) -> Decimal? {
        guard value.isFinite, let number = Decimal(string: String(value), locale: Locale(identifier: "en_US_POSIX")),
              !number.isNaN else { return nil }
        return number
    }
    private func sumSeconds(_ left: Double, _ right: Double) -> Double {
        guard let a = decimal(left), let b = decimal(right) else { return left + right }
        let sum = a + b
        return sum.isNaN ? left + right : NSDecimalNumber(decimal: sum).doubleValue
    }
    private mutating func time(_ value: Double, path: String) throws -> Int {
        let seconds = try nonnegative(value, path: path)
        let exactMS = decimal(seconds).map { $0 * 1000 }
        let rawMS = exactMS.map { NSDecimalNumber(decimal: $0).doubleValue } ?? seconds * 1000
        // Double(Int.max) rounds upward, so require strictly less before converting to Int.
        // Decimal scaling/sums avoid rejecting 0.1+0.2 at exactly 300ms; no upper-bound tolerance.
        guard rawMS.isFinite, exactMS.map({ !$0.isNaN && $0 <= Decimal(options.maxDurationMS) })
                ?? (rawMS <= Double(options.maxDurationMS)), rawMS.rounded() < Double(Int.max) else {
            throw ConversionError("\(path) 总时长超限（上限\(options.maxDurationMS)ms）或时间溢出")
        }
        report.durationMS = max(report.durationMS, rawMS)
        if rawMS != rawMS.rounded() { report.roundedTimes += 1 }
        return Int(rawMS.rounded())
    }
    private mutating func clamped(_ value: Double, range: ClosedRange<Double>) -> Double {
        let limited = min(range.upperBound, max(range.lowerBound, value))
        if limited != value { report.clampedValues += 1 }
        return limited
    }
    private mutating func alias(_ values: [String: JSONNode], primary: String, alias: String,
                                fallback: Double, path: String, range: ClosedRange<Double>? = nil,
                                isDuration: Bool = false) throws -> Double {
        var parsed: [String: Double] = [:]
        for key in [primary, alias] where values[key] != nil {
            var value = try number(values[key], default: fallback, path: path + "." + key)
            if isDuration { value = try nonnegative(value, path: path + "." + key) }
            if let range { value = clamped(value, range: range) }
            parsed[key] = value
        }
        if parsed[primary] != nil, parsed[alias] != nil { report.ignored.append(path + "." + alias + "：被" + primary + "遮蔽") }
        return parsed[primary] ?? parsed[alias] ?? fallback
    }

    private mutating func readEvent(_ node: JSONNode, path: String, pattern: inout HapticPattern) throws {
        report.totalEvents += 1
        let type = try discriminator(node, key: "EventType",
            supported: ["HapticTransient","HapticContinuous","AudioContinuous","AudioCustom"], path: path)
        let haptic = ["HapticTransient", "HapticContinuous"].contains(type)
        guard haptic || ["AudioContinuous","AudioCustom"].contains(type) else {
            report.ignoredEvents += 1
            report.ignored.append(path + "：整体忽略未知事件 " + type)
            return
        }
        var known: Set<String> = ["EventType","Time","EventDuration","Duration"]
        if haptic { known.insert("EventParameters") }
        let values = try fields(node, known: known, path: path)
        let rawStart = try number(values["Time"], default: 0, path: path + ".Time")
        let start = try time(rawStart, path: path + ".Time")
        let duration = try alias(values, primary: "EventDuration", alias: "Duration", fallback: 0, path: path, isDuration: true)
        _ = try time(sumSeconds(rawStart, duration), path: path + ".EventDuration")
        guard haptic else {
            report.ignoredEvents += 1; report.ignored.append(path + ".EventType：忽略事件 " + type)
            return
        }
        report.hapticEvents += 1
        var intensity = 1.0, sharpness = 0.5
        let parameters = try array(values["EventParameters"] ?? .array([]), path: path + ".EventParameters")
        for (index, parameter) in parameters.enumerated() {
            let p = path + ".EventParameters[\(index)]"
            let idFields = try fields(parameter, known: ["ParameterID"], path: p, reportUnknown: false)
            let id = try string(idFields["ParameterID"], path: p + ".ParameterID")
            guard ["HapticIntensity","HapticSharpness"].contains(id) else {
                report.ignored.append(p + "：忽略参数 " + id); continue
            }
            let f = try fields(parameter, known: ["ParameterID","ParameterValue","Value"], path: p)
            let value = try alias(f, primary: "ParameterValue", alias: "Value", fallback: id == "HapticIntensity" ? 1 : 0.5, path: p, range: 0...1)
            if id == "HapticIntensity" { intensity = value } else { sharpness = value }
        }
        let continuous = type == "HapticContinuous"
        if continuous && duration == 0 { report.zeroDurationEvents += 1; return }
        let rawEnd = sumSeconds(rawStart, continuous ? duration : Double(options.transientMS) / 1000)
        var end = try time(rawEnd, path: path + ".end")
        if end <= start {
            let extended = start.addingReportingOverflow(1)
            guard !extended.overflow, extended.partialValue <= options.maxDurationMS else {
                throw ConversionError("\(path) 最小1ms脉冲扩展后超过时长上限")
            }
            end = extended.partialValue; report.roundedTimes += 1
        }
        report.durationMS = max(report.durationMS, Double(end))
        pattern.events.append(HapticEvent(start: start, end: end, intensity: intensity, sharpness: sharpness, continuous: continuous))
    }

    private mutating func readControl(_ node: JSONNode, curve: Bool, order: Int, path: String,
                                     pattern: inout HapticPattern) throws {
        let id = try discriminator(node, key: "ParameterID",
            supported: ["HapticIntensityControl","HapticSharpnessControl"], path: path)
        guard ["HapticIntensityControl","HapticSharpnessControl"].contains(id) else {
            report.ignored.append(path + "：整体忽略控制 " + id); return
        }
        let known: Set<String> = curve ? ["ParameterID","Time","ParameterCurveControlPoints"] : ["ParameterID","Time","ParameterValue","Value"]
        let values = try fields(node, known: known, path: path)
        let rawStart = try number(values["Time"], default: 0, path: path + ".Time")
        let start = try time(rawStart, path: path + ".Time")
        let range: ClosedRange<Double> = id == "HapticIntensityControl" ? 0...1 : -1...1
        let fallback = id == "HapticIntensityControl" ? 1.0 : 0
        var points: [ControlPoint] = []
        if curve {
            let nodes = try array(values["ParameterCurveControlPoints"] ?? .array([]), path: path + ".ParameterCurveControlPoints")
            var rawTimes = Set<Double>()
            for (index, node) in nodes.enumerated() {
                let p = path + ".ParameterCurveControlPoints[\(index)]"
                let f = try fields(node, known: ["Time","ParameterValue","Value"], path: p)
                let relative = try nonnegative(number(f["Time"], default: 0, path: p + ".Time"), path: p + ".Time")
                guard rawTimes.insert(relative).inserted else { throw ConversionError("\(p).Time 原始控制点时间重复") }
                let absoluteTime = sumSeconds(rawStart, relative)
                _ = try time(absoluteTime, path: p + ".Time")
                let value = try alias(f, primary: "ParameterValue", alias: "Value", fallback: fallback, path: p, range: range)
                points.append(ControlPoint(time: absoluteTime, value: value))
            }
            points.sort { $0.time < $1.time }
            if points.isEmpty { report.ignored.append(path + "：空曲线"); return }
        } else {
            let value = try alias(values, primary: "ParameterValue", alias: "Value", fallback: fallback, path: path, range: range)
            points = [ControlPoint(time: rawStart, value: value)]
        }
        report.controls += 1
        pattern.controls.append(DynamicControl(id: id, start: start, order: order, points: points))
    }
}
