// The controller seam.
//
// What the system gives the app about a HID controller, and nothing about what the bytes mean: devices by vendor and
// product, the link each one is on, input reports as they came off the wire (report id included), writes with their
// result, arrival and removal. The byte protocol is DSProtocol's; choosing and holding a controller is the runtime's.
//
// These types are the ones the App already had (`HIDEndpoint`, `HIDSystem`, `HIDInputReport` in DualSenseHID.swift),
// with the system's own types taken out of them. On macOS the implementation is IOHIDManager (PlatformMac); on
// Windows it is SetupAPI and overlapped file I/O (PlatformWindows, P2).

import Foundation

/// The result of a write, an open or a seize: 0 is success, anything else is the system's own code, kept so that a
/// log line names what the system said. macOS: an `IOReturn` (the same 32 bits). Windows: one of `HIDCode`'s values
/// for the cases the runtime tells apart, or the Win32 error.
public typealias HIDResult = Int32

/// The results the runtime itself produces or compares with. The numbers are IOKit's, so that on macOS they are the
/// values the App always used (`kIOReturnSuccess`, `kIOReturnUnsupported`, …) and its logs read the same.
public enum HIDCode {
    public static let success: HIDResult = 0
    /// `kIOReturnBadArgument`
    public static let badArgument = HIDResult(bitPattern: 0xE00002C2)
    /// `kIOReturnUnsupported`
    public static let unsupported = HIDResult(bitPattern: 0xE00002C7)
    /// `kIOReturnNotReady`
    public static let notReady = HIDResult(bitPattern: 0xE00002D8)
}

/// How a controller reaches this machine. `remote`: it is on another machine and its reports come over the handoff
/// link; the system never reports that one, the runtime's own endpoint does.
public enum HIDLink: String, Sendable {
    case usb, bluetooth, remote
}

public enum HIDReportKind: Sendable {
    case input, output, feature
}

/// One report as it came from the device: `bytes` are the wire's, the report id first when the system delivers it so.
public struct HIDInputReport {
    public var result: HIDResult
    public var type: HIDReportKind
    public var reportID: UInt32
    public var bytes: [UInt8]
    /// The link the report came over. The system's side leaves the default; the connection stamps the endpoint's.
    public var transport: HIDLink
    public init(result: HIDResult = HIDCode.success, type: HIDReportKind = .input, reportID: UInt32 = 1,
                bytes: [UInt8], transport: HIDLink = .usb) {
        self.result = result; self.type = type; self.reportID = reportID; self.bytes = bytes; self.transport = transport
    }
}

/// One HID interface of one device. A device that leaves and comes back is a new endpoint with a new `id`.
public final class HIDEndpoint {
    public let id: UInt64, vendor: Int, product: Int, transport: String, usagePage: Int, usage: Int
    /// Writes one output report, the report id first, and says what the system answered. The bytes are the wire's:
    /// what a system wants padded or cut to its own report length, its implementation pads or cuts.
    public let write: ([UInt8]) -> HIDResult
    /// Input reports from now on, on the engine, in the order they came; returns the cancel.
    public var subscribeInput: ((@escaping (HIDInputReport) -> Void) -> (() -> Void))?
    /// Installs (or with nil removes) the receiver of a Bluetooth device's microphone reports, called on the system's
    /// own reading thread. Those reports then never come through `subscribeInput`. Nil for a device without one.
    public var microphoneReports: (((([UInt8]) -> Void)?) -> Void)?
    /// Seize (true) or release (false) the device; the open handle and its writes stay the same. A system where
    /// devices are always shared (Windows) answers `HIDCode.unsupported`.
    public var exclusive: (Bool) -> HIDResult = { _ in HIDCode.unsupported }
    /// Reads a feature report of at most `length` bytes (the report id first), or nil when the device refuses.
    /// Windows needs it: a Bluetooth controller sends full reports only after report 0x05 was read once.
    public var readFeature: ((_ reportID: UInt8, _ length: Int) -> [UInt8]?)?
    /// A controller on another machine (`remote`): voice-coil PCM and the microphone go there, where the device is.
    public var remote: RemoteHooks?
    /// A USB controller whose Bluetooth link is alive too: its coils move only through that link (measured, XP-203
    /// work.md), so their audio packets go there, sealed as for Bluetooth. Returns that link's writer, nil when there
    /// is none now; the USB audio device then plays them as usual.
    public var bluetoothAudio: () -> (([UInt8]) -> HIDResult)? = { nil }
    public struct RemoteHooks {
        public var coils: (_ left: [Float], _ right: [Float]) -> Bool
        public var stopCoils: () -> Void
        public var microphone: (Bool) -> HIDResult
        public init(coils: @escaping (_ left: [Float], _ right: [Float]) -> Bool, stopCoils: @escaping () -> Void,
                    microphone: @escaping (Bool) -> HIDResult) {
            self.coils = coils; self.stopCoils = stopCoils; self.microphone = microphone
        }
    }
    public init(id: UInt64, vendor: Int, product: Int, transport: String, usagePage: Int, usage: Int,
                write: @escaping ([UInt8]) -> HIDResult) {
        self.id = id; self.vendor = vendor; self.product = product; self.transport = transport
        self.usagePage = usagePage; self.usage = usage; self.write = write
    }
    /// The link, from the name the system gives it ("USB", "Bluetooth"); nil for one the app does not handle.
    public var link: HIDLink? { HIDLink(rawValue: transport.lowercased()) }
}

/// The system's controllers: arrival and removal from `start` on, what is there now, and an end to both.
public protocol HIDTransport {
    /// Starts watching. `matched` and `removed` (the endpoint's id) are called on the engine. The result is the
    /// system's answer to opening its device list.
    func start(matched: @escaping (HIDEndpoint) -> Void, removed: @escaping (UInt64) -> Void) -> HIDResult
    /// Every matching device there is now. After a wake-up this is how the runtime finds what changed.
    func scan() -> [HIDEndpoint]
    func stop()
}

/// A transport as three closures: what the runtime holds, what tests build, and how two transports become
/// one (this machine's controllers and the one on the other machine).
public struct HIDSystem {
    /// Every program shares its devices, there is no seize (Windows): `HIDCode.unsupported` is then no failure.
    public var shared = false
    public var start: (@escaping (HIDEndpoint) -> Void, @escaping (UInt64) -> Void) -> HIDResult
    public var scan: () -> [HIDEndpoint]
    public var stop: () -> Void
    public init(start: @escaping (@escaping (HIDEndpoint) -> Void, @escaping (UInt64) -> Void) -> HIDResult,
                scan: @escaping () -> [HIDEndpoint], stop: @escaping () -> Void, shared: Bool = false) {
        self.start = start; self.scan = scan; self.stop = stop; self.shared = shared
    }
    public init(_ transport: any HIDTransport, shared: Bool = false) {
        self.init(start: { transport.start(matched: $0, removed: $1) }, scan: { transport.scan() }, stop: { transport.stop() }, shared: shared)
    }
    /// Two systems as one. The result of `start` is the first one's.
    public static func combined(_ local: Self, _ other: Self) -> Self {
        .init(start: { matched, removed in
            let result = local.start(matched, removed); _ = other.start(matched, removed); return result
        }, scan: { local.scan() + other.scan() }, stop: { local.stop(); other.stop() }, shared: local.shared)
    }
}
