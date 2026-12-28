// A controller system for tests (XP-107): devices a test plugs in and pulls out, every write kept, input reports
// delivered when the test says so. Everything happens on the calling thread, in the order it was asked for.

import Foundation
import PAL

public final class FakeHID: HIDTransport {
    public struct Write: Equatable {
        public let device: UInt64
        public let bytes: [UInt8]
    }

    private final class Device {
        let endpoint: HIDEndpoint
        var receivers: [Int: (HIDInputReport) -> Void] = [:]
        var next = 0
        var microphone: (([UInt8]) -> Void)?
        var seized = false
        init(_ endpoint: HIDEndpoint) { self.endpoint = endpoint }
    }

    private var devices: [UInt64: Device] = [:]
    private var order: [UInt64] = []
    private var matched: ((HIDEndpoint) -> Void)?, removed: ((UInt64) -> Void)?
    public private(set) var started = false
    /// Every write to any device, in order.
    public private(set) var writes: [Write] = []
    /// What `start` answers; anything but success and nothing is watched.
    public var startResult = HIDCode.success
    /// What a write answers. The write is kept either way.
    public var writeResult: (Write) -> HIDResult = { _ in HIDCode.success }
    /// What a seize or release answers.
    public var exclusiveResult: (_ device: UInt64, _ seize: Bool) -> HIDResult = { _, _ in HIDCode.success }
    /// Every write comes straight back as an input report with the same bytes (the loop-back check of design.md §3).
    public var loopsBack = false
    /// Which input reports are microphone audio: those go to the microphone receiver while one is installed and
    /// never to the input subscribers, as on the real system. The protocol knows which; the test passes it in.
    public var isMicrophone: ([UInt8]) -> Bool = { _ in false }
    /// Feature reports a device answers with, by device and report id.
    public var features: [UInt64: [UInt8: [UInt8]]] = [:]

    public init() {}

    public func start(matched: @escaping (HIDEndpoint) -> Void, removed: @escaping (UInt64) -> Void) -> HIDResult {
        guard startResult == HIDCode.success else { return startResult }
        self.matched = matched; self.removed = removed; started = true
        return HIDCode.success
    }
    public func scan() -> [HIDEndpoint] { order.compactMap { devices[$0]?.endpoint } }
    public func stop() { matched = nil; removed = nil; started = false }

    /// Plugs a device in. Reported to `matched` when the system is started; `scan` lists it either way.
    @discardableResult
    public func attach(id: UInt64, vendor: Int = 0x054C, product: Int = 0x0CE6, link: HIDLink = .usb,
                       usagePage: Int = 1, usage: Int = 5) -> HIDEndpoint {
        let name = link == .usb ? "USB" : link == .bluetooth ? "Bluetooth" : link.rawValue
        let endpoint = HIDEndpoint(id: id, vendor: vendor, product: product, transport: name, usagePage: usagePage,
                                   usage: usage) { [weak self] bytes in
            guard let self, self.devices[id] != nil else { return HIDCode.notReady }
            let write = Write(device: id, bytes: bytes)
            self.writes.append(write)
            let result = self.writeResult(write)
            if result == HIDCode.success, self.loopsBack {
                self.deliver(id, HIDInputReport(reportID: UInt32(bytes.first ?? 0), bytes: bytes, transport: link))
            }
            return result
        }
        let device = Device(endpoint)
        endpoint.subscribeInput = { [weak device] receive in
            guard let device else { return {} }
            device.next += 1; let key = device.next
            device.receivers[key] = receive
            return { [weak device] in device?.receivers[key] = nil }
        }
        endpoint.microphoneReports = { [weak device] receive in device?.microphone = receive }
        endpoint.exclusive = { [weak self, weak device] seize in
            guard let self, let device else { return HIDCode.notReady }
            let result = self.exclusiveResult(id, seize)
            if result == HIDCode.success { device.seized = seize }
            return result
        }
        endpoint.readFeature = { [weak self] report, length in
            self?.features[id]?[report].map { Array($0.prefix(length)) }
        }
        devices[id] = device; order.append(id)
        matched?(endpoint)
        return endpoint
    }

    /// Pulls a device out.
    public func detach(_ id: UInt64) {
        guard devices.removeValue(forKey: id) != nil else { return }
        order.removeAll { $0 == id }
        removed?(id)
    }

    /// One input report from the device, to its subscribers in the order they subscribed.
    public func deliver(_ id: UInt64, _ report: HIDInputReport) {
        guard let device = devices[id] else { return }
        if report.type == .input, isMicrophone(report.bytes), let microphone = device.microphone { microphone(report.bytes); return }
        for key in device.receivers.keys.sorted() { device.receivers[key]?(report) }
    }

    public func isSeized(_ id: UInt64) -> Bool { devices[id]?.seized ?? false }
    public func subscribers(_ id: UInt64) -> Int { devices[id]?.receivers.count ?? 0 }
}
