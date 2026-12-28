import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil

/// USB protocol values and relative movement. No controller, clock or event-posting dependencies.
package enum TouchpadInput {
    package struct Contact: Equatable {
        package let id: Int, x: Int, y: Int
        package init(id: Int, x: Int, y: Int) { self.id = id; self.x = x; self.y = y }
    }
    package enum Frame: Equatable { case ignored, invalid, contacts([Contact]) }
    package struct Configuration: Equatable {
        package let sensitivity: Double, deadzone: Double, acceleration: Double
        /// CFG-INPUT: two frames further apart than this start a new stroke (`parameters.touchpadMaxGap`).
        package var maximumGap = 0.1
        package init(sensitivity: Double = 0.35, deadzone: Double = 1, acceleration: Double = 0, maximumGap: Double = 0.1) {
            self.maximumGap = Self.valid(maximumGap, 0.03...0.5) ? maximumGap : 0.1
            self.sensitivity = Self.valid(sensitivity, 0.01...5) ? sensitivity : 0.35
            self.deadzone = Self.valid(deadzone, 0...20) ? deadzone : 1
            self.acceleration = Self.valid(acceleration, 0...3) ? acceleration : 0
        }
        private static func valid(_ value: Double, _ bounds: ClosedRange<Double>) -> Bool {
            value.isFinite && bounds.contains(value)
        }
        package static func parse(_ arguments: [String], notice: (String) -> Void = { print($0) }) -> Self {
            func number(_ flag: String, _ fallback: Double, _ bounds: ClosedRange<Double>) -> Double {
                guard let index = arguments.firstIndex(of: flag) else { return fallback }
                if index+1 < arguments.count, let value = Double(arguments[index+1]), valid(value,bounds) { return value }
                notice(L10n.t("app.touchpadInput.flag.error", ["flag": flag, "fallback": fallback]))
                return fallback
            }
            return .init(sensitivity:number("--touchpad-sensitivity",0.35,0.01...5),
                         deadzone:number("--touchpad-deadzone",1,0...20),
                         acceleration:number("--touchpad-acceleration",0,0...3))
        }
    }
    /// Linux hid-playstation v6.12: USB ID 1, 64 bytes including ID; contact slots at 33/37.
    /// The explicitly supported ID-less callback layout is 63 bytes, with metadata ID 1.
    package static func decode(reportID: UInt32, bytes: [UInt8], transport: ControllerTransport = .usb) -> Frame {
        let offset: Int
        switch transport {
        case .usb:
            guard reportID == 1 else { return .ignored }
            if bytes.count == 64, bytes[0] == 1 { offset = 33 }
            else if bytes.count == 63 { offset = 32 }
            else { return .invalid }
        case .remote: return .ignored  // forwarded reports keep their own layout
        case .bluetooth:
            guard reportID == BluetoothReport.id else { return .ignored }
            if bytes.count >= 2, bytes[0] == BluetoothReport.id, bytes[1] & 2 != 0 { return .ignored }
            guard BluetoothReport.validInput(bytes) else { return .invalid }
            offset = 34
        }
        var points: [Contact] = []
        for index in [offset, offset+4] where bytes[index] & 0x80 == 0 {
            let point = Contact(id:Int(bytes[index] & 0x7f),
                                x:Int(bytes[index+1]) | (Int(bytes[index+2] & 15) << 8),
                                y:Int(bytes[index+2] >> 4) | (Int(bytes[index+3]) << 4))
            guard valid(point), !points.contains(where:{$0.id == point.id}) else { return .invalid }
            points.append(point)
        }
        return .contacts(points)
    }
    private static func valid(_ p: Contact) -> Bool {
        (0..<128).contains(p.id) && (0..<1920).contains(p.x) && (0..<1080).contains(p.y)
    }
    /// DUO-TALK (B4): when each report of a controller on the other Mac was made, from its sensor clock (3 MHz,
    /// wrapping). Its reports come over Wi-Fi/TCP in bursts: by arrival time a stall longer than `maximumGap` ends the
    /// stroke and drops the movement made during it, so the pointer moves less than on the Mac the controller is on.
    /// The time follows the controller's own spacing. A clock that does not move, jumps back or skips more than a
    /// second, or one that drifts `resync` away from the arrivals, starts again from the arrival.
    package struct SensorClock {
        package static let resync = 1.5
        private var last: (sensor: UInt32, time: Double)?
        package init() {}
        package mutating func time(sensor: UInt32, arrived now: Double) -> Double {
            var time = now
            if let last {
                let step = Double(sensor &- last.sensor) / InputReport.timestampHz
                let next = last.time + step
                if step > 0, step <= 1, abs(now - next) <= Self.resync { time = next }
            }
            last = (sensor, time)
            return time
        }
    }
    package struct Motion {
        private let configuration: Configuration
        private var last: (Contact, Double)?
        private var remainderX = 0.0, remainderY = 0.0
        private static let accelerationReference = 1000.0
        package init(configuration: Configuration = .init()) { self.configuration = configuration }
        package mutating func reset() { last=nil; remainderX=0; remainderY=0 }
        package mutating func receive(_ frame: Frame, at time: Double, multiplier: Double = 1) -> [DesktopInput.Output] {
            if frame == .ignored { return [] }
            guard case .contacts(let points) = frame, points.count == 1, let point = points.first,
                  valid(point), time.isFinite, multiplier.isFinite, multiplier >= 0 else { reset(); return [] }
            guard let (previous, since) = last, previous.id == point.id,
                  time > since, time-since <= configuration.maximumGap else {
                reset(); last=(point,time); return []
            }
            last=(point,time)
            let dx=Double(point.x)-Double(previous.x), dy=Double(point.y)-Double(previous.y)
            let radius=hypot(dx,dy)
            guard radius > configuration.deadzone else { return [] }
            let acceleration=1+configuration.acceleration*min(radius/(time-since)/Self.accelerationReference,1)
            let scale=(radius-configuration.deadzone)/radius * configuration.sensitivity * acceleration * multiplier
            remainderX += dx*scale; remainderY += dy*scale
            let x=remainderX.rounded(.towardZero), y=remainderY.rounded(.towardZero)
            remainderX -= x; remainderY -= y
            return x == 0 && y == 0 ? [] : [.move(x,y)]
        }
    }
}
