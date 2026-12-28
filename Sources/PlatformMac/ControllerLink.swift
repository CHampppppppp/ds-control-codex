// 经 IOHID 与 USB DualSense 通信：发输出报告（音圈解锁、扳机、扬声器路由），收输入报告（InputReport 解析）。
//
// - 非独占打开（kIOHIDOptionsTypeNone）：实测可与运行中的 DS Control 同时读输入。
//   但 DS Control 运行时会持续发「震动选择」0x02，音圈不可能工作，所以试验程序仍要求先退出它。
// - 只匹配 USB：蓝牙下没有音频设备，也不做蓝牙触感（非目标）。
// - 回调都在主线程 run loop 上。
//
// XP-103：从 Sources/VoiceCoil 搬来（设备那一半进平台模块，design.md §1），逻辑没有改。
// **这一步是在 Windows 上做的，这个文件没有在 Mac 上编译过。**

import Foundation
import IOKit.hid
import VoiceCoil

public final class ControllerLink {
    /// 连接建立时是否先发解锁报告（OutputReport.unlock()）。默认开；调试开关用来跑失败基线。
    public var unlockOnConnect = true
    /// 连接 / 断开时回调（主线程）。
    public var onConnectionChange: ((Bool) -> Void)?
    /// 每个输入报告（USB 约 250 Hz，主线程）。原始字节给 `--dump-input` 录测试数据用。
    public var onInput: ((InputState, [UInt8]) -> Void)?
    /// 连接时从特征报告 0x05 读到的 IMU 校准；读不到用 identity。
    public private(set) var calibration = ImuCalibration.identity
    /// 校准特征报告原始字节（带报告 ID）；没读到为空。
    public private(set) var calibrationBytes: [UInt8] = []
    public private(set) var state = OutputState()

    private let manager: IOHIDManager
    private var device: IOHIDDevice?
    /// IOHID 往这里写输入报告；设备存在期间必须一直有效，所以随对象分配、随对象释放。
    private let inputBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: InputReport.length)

    public static let vendorID = 0x054C
    public static let productIDs = [0x0CE6, 0x0DF2]   // DualSense、DualSense Edge

    public init() {
        manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matching = Self.productIDs.map {
            [kIOHIDVendorIDKey: Self.vendorID, kIOHIDProductIDKey: $0,
             kIOHIDDeviceUsagePageKey: 1, kIOHIDDeviceUsageKey: 5] as CFDictionary
        }
        IOHIDManagerSetDeviceMatchingMultiple(manager, matching as CFArray)
    }

    deinit { inputBuffer.deallocate() }

    public func start() {
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { ctx, _, _, dev in
            Unmanaged<ControllerLink>.fromOpaque(ctx!).takeUnretainedValue().attach(dev)
        }, ctx)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { ctx, _, _, dev in
            Unmanaged<ControllerLink>.fromOpaque(ctx!).takeUnretainedValue().detach(dev)
        }, ctx)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
    }

    /// 发复位报告并关闭。正常退出时调用；`reset: false` 只关闭、不发任何报告（`--dump-input` 用）。
    public func stop(reset: Bool = true) {
        if reset, device != nil { send(OutputReport.reset()) }
        IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        device = nil
    }

    /// 改输出状态并整份发送。
    public func update(_ change: (inout OutputState) -> Void) {
        change(&state)
        send(OutputReport.make(state))
    }

    /// 立刻发一次解锁报告。
    @discardableResult
    public func unlock() -> IOReturn { send(OutputReport.unlock()) }

    @discardableResult
    public func send(_ report: [UInt8]) -> IOReturn {
        guard let device else { return kIOReturnNotOpen }
        return IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, CFIndex(report[0]), report, report.count)
    }

    private func attach(_ dev: IOHIDDevice) {
        let transport = (IOHIDDeviceGetProperty(dev, kIOHIDTransportKey as CFString) as? String)?.lowercased()
        guard transport == "usb", device == nil else { return }
        guard IOHIDDeviceOpen(dev, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess else { return }
        device = dev
        calibrationBytes = readCalibration(dev)
        calibration = InputReport.parseCalibration(calibrationBytes)
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDDeviceRegisterInputReportCallback(dev, inputBuffer, InputReport.length, { ctx, result, _, _, _, report, length in
            guard result == kIOReturnSuccess, let ctx else { return }
            Unmanaged<ControllerLink>.fromOpaque(ctx).takeUnretainedValue().received(Array(UnsafeBufferPointer(start: report, count: length)))
        }, ctx)
        if unlockOnConnect { unlock() }
        if state != OutputState() { send(OutputReport.make(state)) }
        onConnectionChange?(true)
    }

    private func received(_ bytes: [UInt8]) {
        guard let s = InputReport.parse(bytes, calibration: calibration) else { return }
        onInput?(s, bytes)
    }

    private func readCalibration(_ dev: IOHIDDevice) -> [UInt8] {
        var buf = [UInt8](repeating: 0, count: InputReport.calibrationLength)
        buf[0] = InputReport.calibrationReportID
        var len = buf.count
        let r = IOHIDDeviceGetReport(dev, kIOHIDReportTypeFeature, CFIndex(InputReport.calibrationReportID), &buf, &len)
        return r == kIOReturnSuccess ? Array(buf.prefix(len)) : []
    }

    private func detach(_ dev: IOHIDDevice) {
        guard dev == device else { return }
        device = nil
        onConnectionChange?(false)
    }
}
