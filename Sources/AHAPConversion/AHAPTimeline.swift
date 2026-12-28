import Foundation

struct HapticEvent {
    let start: Int, end: Int
    let intensity: Double, sharpness: Double
    let continuous: Bool
}

struct ControlPoint {
    let time: Double, value: Double
}

struct DynamicControl {
    let id: String
    let start: Int, order: Int
    let points: [ControlPoint]
    func value(at milliseconds: Int) -> Double {
        let time = Double(milliseconds) / 1000
        guard let first = points.first, let last = points.last else { return 0 }
        if time <= first.time { return first.value }
        if time >= last.time { return last.value }
        // Strictly increasing ORIGINAL times: rounded sampling boundaries may coincide.
        var low = 0, high = points.count - 1
        while high - low > 1 {
            let middle = (low + high) / 2
            if points[middle].time <= time { low = middle } else { high = middle }
        }
        let a = points[low], b = points[high]
        return a.value + (b.value - a.value) * ((time - a.time) / (b.time - a.time))
    }
}

struct HapticPattern {
    var events: [HapticEvent] = []
    var controls: [DynamicControl] = []
}

func render(_ pattern: HapticPattern, options: ConversionOptions, report: inout ConversionReport) throws -> [MotorPulse] {
    var boundaries = Set<Int>()
    for event in pattern.events {
        boundaries.insert(event.start); boundaries.insert(event.end)
        var time = event.start - event.start % options.sampleMS
        while time < event.end {
            if time > event.start { boundaries.insert(time) }
            let next = time.addingReportingOverflow(options.sampleMS)
            if next.overflow { break }
            time = next.partialValue
        }
    }
    let controls = pattern.controls.sorted {
        $0.start == $1.start ? $0.order < $1.order : $0.start < $1.start
    }
    for control in controls {
        boundaries.insert(control.start)
        for point in control.points { boundaries.insert(Int((point.time * 1000).rounded())) }
    }
    let times = boundaries.sorted()
    guard times.count >= 2 else { return [] }
    var pulses: [MotorPulse] = []
    var controlIndex = 0
    var active: [String: DynamicControl] = [:]
    for i in 0..<(times.count - 1) {
        let time = times[i], end = times[i + 1]
        while controlIndex < controls.count, controls[controlIndex].start <= time {
            let control = controls[controlIndex]
            active[control.id] = control
            controlIndex += 1
        }
        let intensityControl = active["HapticIntensityControl"]?.value(at: time) ?? 1
        let sharpnessControl = active["HapticSharpnessControl"]?.value(at: time) ?? 0
        var strong = 0, weak = 0
        for event in pattern.events where event.start <= time && time < event.end {
            let rawIntensity = event.intensity * intensityControl * options.gain
            let rawSharpness = event.sharpness + (event.continuous ? sharpnessControl : 0)
            let intensity = min(1, max(0, rawIntensity)), sharpness = min(1, max(0, rawSharpness))
            if intensity != rawIntensity || sharpness != rawSharpness { report.saturatedSamples += 1 }
            strong = max(strong, Int((255 * intensity * pow(1 - sharpness, options.sharpnessPower)).rounded()))
            weak = max(weak, Int((255 * intensity * pow(sharpness, options.sharpnessPower)).rounded()))
        }
        guard strong > 0 || weak > 0 else { continue }
        if let previous = pulses.last, previous.atMS + previous.durationMS == time,
           previous.strong == strong, previous.weak == weak {
            pulses[pulses.count - 1].durationMS += end - time
        } else {
            pulses.append(MotorPulse(atMS: time, durationMS: end - time, strong: strong, weak: weak))
        }
    }
    return pulses
}
