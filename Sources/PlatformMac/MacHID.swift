// MacHID.swift — the macOS half of PAL's controller seam (XP-107): IOHIDManager on its own run-loop thread.
//
// Moved as it was from the App's DualSenseHID.swift (`HIDInputSubscription`, `HIDThread`, `SystemHIDMonitor`). The
// only changes: which devices to match, how large the input buffer must at least be and which reports are
// microphone audio now come in as parameters (they are the protocol's to know, and this module does not know the
// protocol); results are `HIDResult` (the same 32 bits as `IOReturn`).
//
// Threads, as before: the manager is scheduled on the HID thread (common modes); arrival, removal and every input
// report but microphone audio go on to the main queue in order; microphone reports are handed over on the HID
// thread itself (BT-CAPTURE D1).
//
// One controller on both links (XP-203, as on Windows): plugged in while connected over Bluetooth, a DualSense is two
// devices here, both sending full reports, and the runtime would see two controllers and use neither. It is one
// controller, used over the cable while it is plugged in: the cable's data is steadier (the maintainer's call,
// 2026-12-22). So the Bluetooth device is kept from the runtime until the cable goes, and seized meanwhile, so that
// macOS does not act on its buttons (PS, Create) while the App reads the cable. Windows measured that the coils do not
// move over the cable while Bluetooth is connected; on a Mac that is not measured yet.
// A seized device's input is hidden from macOS's idle timer (V6a), so a Bluetooth link held back for 15 minutes may be
// dropped by macOS; after the cable goes, a press of PS brings it back (not measured).
// The coils move only over Bluetooth while that link is alive (Windows measured it, XP-203 work.md): the cable's
// endpoint hands out the held-back link's writer (`bluetoothAudio`), and the coil packets go there. The seize is this
// App's own open, so the writes go through while macOS still sees no buttons.
// Which two are one: the Bluetooth device's serial number is its address; a cable's address is in its pairing
// feature report. Two different controllers stay two.

import Foundation
import IOKit
import IOKit.hid
import PAL

public enum MacHID {
    /// The controllers of one vendor and its products on the given usage. `inputBuffer`: the least room for one
    /// input report (a Bluetooth device may declare less than it sends). `isMicrophone`: which input reports of a
    /// Bluetooth device are microphone audio.
    public static func system(vendor: Int, products: [Int], usagePage: Int, usage: Int, inputBuffer: Int,
                              isMicrophone: @escaping ([UInt8]) -> Bool) -> HIDSystem {
        let monitor=SystemHIDMonitor(vendor:vendor,products:products,usagePage:usagePage,usage:usage,
                                     inputBuffer:inputBuffer,isMicrophone:isMicrophone)
        return .init(start:monitor.start,scan:monitor.scan,stop:monitor.stop)
    }
}

extension HIDReportKind {
    init(_ type: IOHIDReportType) {
        self = type == kIOHIDReportTypeInput ? .input : type == kIOHIDReportTypeOutput ? .output : .feature
    }
}

/// One input registration per device, made once and never undone. IOKit can keep delivering to a callback
/// after it is "unregistered" (seen as a jump through a freed context on 恢复默认 + 应用), so the context and
/// report buffer are retained for the process lifetime and subscribers only come and go in `receivers`.
/// Reports arrive on the HID thread (BT-CAPTURE D1): microphone frames go to `microphone` right there, everything
/// else to the receivers on the main thread, in order.
private final class HIDInputSubscription {
    let buffer: UnsafeMutablePointer<UInt8>, capacity: Int, bluetooth: Bool
    let isMicrophone: ([UInt8]) -> Bool
    private var receivers: [Int:(HIDInputReport) -> Void] = [:], next=0   // main thread
    private let lock=NSLock()
    private var microphone: (([UInt8]) -> Void)?   // under `lock`
    func receiveMicrophone(_ receive: (([UInt8]) -> Void)?) { lock.withLock { microphone=receive } }
    init?(device: IOHIDDevice, bluetooth: Bool, minimum: Int, isMicrophone: @escaping ([UInt8]) -> Bool) {
        self.bluetooth=bluetooth; self.isMicrophone=isMicrophone
        let requested=(IOHIDDeviceGetProperty(device,kIOHIDMaxInputReportSizeKey as CFString) as? Int) ?? 64
        guard requested <= 4096 else { print("⚠️ HID输入报告尺寸过大，触摸输入未订阅"); return nil }
        capacity=max(minimum,requested)
        buffer = .allocate(capacity:capacity)
        IOHIDDeviceRegisterInputReportCallback(device,buffer,capacity,{ context,result,_,type,id,bytes,count in
            guard let context else { return }
            let subscription=Unmanaged<HIDInputSubscription>.fromOpaque(context).takeUnretainedValue()
            let valid=count >= 0 && count <= subscription.capacity
            let report=HIDInputReport(result:valid ? result:kIOReturnBadArgument,type:HIDReportKind(type),reportID:id,
                                      bytes:valid ? Array(UnsafeBufferPointer(start:bytes,count:count)):[])
            if subscription.bluetooth, type == kIOHIDReportTypeInput, subscription.isMicrophone(report.bytes) {
                subscription.lock.withLock { subscription.microphone }?(report.bytes); return
            }
            DispatchQueue.main.async { for receive in subscription.receivers.values { receive(report) } }
        },Unmanaged.passRetained(self).toOpaque())
    }
    /// Removing a receiver is safe from inside a report: delivery iterates a copy.
    func attach(_ receive: @escaping (HIDInputReport) -> Void) -> () -> Void {
        next += 1; let key=next
        receivers[key]=receive
        return { [self] in receivers[key]=nil }
    }
}

/// BT-CAPTURE D1: the controllers' own run loop, on a high-priority thread. Microphone reports are handled here;
/// matching, removal and every other report go on to the main thread as before, so a busy main thread (the window's
/// status once held a third of it) no longer leaves holes in the Bluetooth microphone.
private final class HIDThread {
    static let shared=HIDThread()
    let runLoop: CFRunLoop
    private init() {
        var loop: CFRunLoop?
        let ready=DispatchSemaphore(value:0)
        let thread=Thread {
            loop=CFRunLoopGetCurrent()
            RunLoop.current.add(NSMachPort(),forMode:.default)   // keeps the loop alive before anything is scheduled
            ready.signal()
            while true { RunLoop.current.run(mode:.default,before:.distantFuture) }
        }
        thread.name="ds-control.hid"; thread.qualityOfService = .userInteractive; thread.start()
        ready.wait(); runLoop=loop!
    }
    /// Runs `work` on this thread and waits for it: opening and closing a device happen where its reports are read.
    func sync<T>(_ work: @escaping () -> T) -> T {
        if CFRunLoopGetCurrent() === runLoop { return work() }
        var result: T?
        let done=DispatchSemaphore(value:0)
        CFRunLoopPerformBlock(runLoop,CFRunLoopMode.defaultMode.rawValue) { result=work(); done.signal() }
        CFRunLoopWakeUp(runLoop); done.wait()
        return result!
    }
}

private final class SystemHIDMonitor {
    private let vendor: Int, products: [Int], usagePage: Int, usage: Int, inputBuffer: Int
    private let isMicrophone: ([UInt8]) -> Bool
    init(vendor: Int, products: [Int], usagePage: Int, usage: Int, inputBuffer: Int, isMicrophone: @escaping ([UInt8]) -> Bool) {
        self.vendor=vendor; self.products=products; self.usagePage=usagePage; self.usage=usage
        self.inputBuffer=inputBuffer; self.isMicrophone=isMicrophone
    }
    private var manager: IOHIDManager?
    private var matched: ((HIDEndpoint) -> Void)?, removed: ((UInt64) -> Void)?
    /// A removed device no longer has a registry entry to ask, so its identity must be remembered
    /// from the match; otherwise the removal is reported as ID 0 and the old endpoint lingers
    /// as a phantom second controller.
    private var known: [IOHIDDevice:UInt64] = [:]
    private var inputs: [IOHIDDevice:HIDInputSubscription] = [:]
    /// Each device's controller address, once read (nil: none to be had); main thread.
    private var addresses: [IOHIDDevice:String?] = [:]
    /// Bluetooth devices kept from the runtime (and seized) while the same controller is on a cable; main thread.
    private var heldBack: Set<IOHIDDevice> = []
    private func bluetooth(_ device: IOHIDDevice) -> Bool {
        (IOHIDDeviceGetProperty(device,kIOHIDTransportKey as CFString) as? String)?.lowercased() == "bluetooth"
    }
    /// The controller's Bluetooth address, twelve lowercase hexadecimal digits.
    private func address(_ device: IOHIDDevice) -> String? {
        if let known=addresses[device] { return known }
        var found: String?
        if bluetooth(device) {
            let serial=(IOHIDDeviceGetProperty(device,kIOHIDSerialNumberKey as CFString) as? String ?? "").lowercased().filter(\.isHexDigit)
            found=serial.count == 12 ? serial:nil
        } else {
            // DualSense feature report 0x09: the report id, then the controller's address lowest byte first.
            found=HIDThread.shared.sync {
                var bytes=[UInt8](repeating:0,count:20), length=CFIndex(bytes.count)
                guard IOHIDDeviceGetReport(device,kIOHIDReportTypeFeature,0x09,&bytes,&length) == kIOReturnSuccess,length >= 7 else { return nil }
                let start=bytes[0] == 0x09 ? 1:0
                return bytes[start..<start+6].reversed().map { ($0 < 16 ? "0":"") + String($0,radix:16) }.joined()
            }
            if found == "000000000000" { found=nil }
        }
        addresses[device]=found
        return found
    }
    /// The Bluetooth devices to keep back among `devices`: those whose controller is also among them on a cable.
    private func linksToHold(_ devices: Set<IOHIDDevice>) -> Set<IOHIDDevice> {
        let wireless=devices.filter(bluetooth)
        guard !wireless.isEmpty else { return [] }
        let cabled=Set(devices.filter { !bluetooth($0) }.compactMap(address))
        return wireless.filter { address($0).map(cabled.contains) == true }
    }
    /// The held-back Bluetooth link of the controller on this cable; main thread.
    private func heldTwin(of cable: IOHIDDevice) -> IOHIDDevice? {
        guard !heldBack.isEmpty, let mine=address(cable) else { return nil }
        return heldBack.first { address($0) == mine }
    }
    private var present: Set<IOHIDDevice> {
        guard let manager else { return [] }
        return IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> ?? []
    }
    /// Holds back the Bluetooth devices that now have a cabled twin, and gives back those that no longer do. `leaving`: a
    /// device whose removal is being reported (the manager may still list it).
    private func reconcileLinks(leaving: IOHIDDevice? = nil) {
        var devices=present
        if let leaving { devices.remove(leaving) }
        let hold=linksToHold(devices)
        for link in hold.subtracting(heldBack) {
            heldBack.insert(link)
            // Reported first, so the runtime lets go of it (and its seize) before it is seized here.
            removed?(id(link))
            HIDThread.shared.sync {
                _=IOHIDDeviceClose(link,IOOptionBits(kIOHIDOptionsTypeNone))
                if IOHIDDeviceOpen(link,IOOptionBits(kIOHIDOptionsTypeSeizeDevice)) != kIOReturnSuccess {
                    _=IOHIDDeviceOpen(link,IOOptionBits(kIOHIDOptionsTypeNone))
                }
            }
        }
        for link in heldBack.subtracting(hold) {
            heldBack.remove(link)
            guard devices.contains(link) else { continue }
            HIDThread.shared.sync {
                _=IOHIDDeviceClose(link,IOOptionBits(kIOHIDOptionsTypeSeizeDevice))
                _=IOHIDDeviceOpen(link,IOOptionBits(kIOHIDOptionsTypeNone))
            }
            matched?(endpoint(link))
        }
    }
    private func id(_ device: IOHIDDevice) -> UInt64 {
        if let id=known[device] { return id }
        var id: UInt64=0
        IORegistryEntryGetRegistryEntryID(IOHIDDeviceGetService(device),&id)
        if id != 0 { known[device]=id }
        return id
    }
    private func endpoint(_ device: IOHIDDevice) -> HIDEndpoint {
        func number(_ key:String) -> Int { IOHIDDeviceGetProperty(device,key as CFString) as? Int ?? 0 }
        let endpoint=HIDEndpoint(id:id(device),vendor:number(kIOHIDVendorIDKey),product:number(kIOHIDProductIDKey),
            transport:IOHIDDeviceGetProperty(device,kIOHIDTransportKey as CFString) as? String ?? "",
            usagePage:number(kIOHIDPrimaryUsagePageKey),usage:number(kIOHIDPrimaryUsageKey)) { report in
                guard let first=report.first else { return kIOReturnBadArgument }
                return IOHIDDeviceSetReport(device,kIOHIDReportTypeOutput,CFIndex(first),report,report.count)
            }
        let bluetooth=endpoint.link == .bluetooth
        endpoint.exclusive = { seize in HIDThread.shared.sync {
            // Design 4.2: the seize is an open with the seize option on the App's own handle. The manager already
            // opened that handle shared, and an open on an open handle changes nothing (probe 2026-11-19: another
            // process could still seize, and macOS's controller driver kept reading the microphone frames). So the
            // handle is closed and reopened seized, then closed and reopened shared to release; input reports and
            // the input callback carry on across both (probe: 161 reports in 2.5 s while seized).
            if seize {
                _=IOHIDDeviceClose(device,IOOptionBits(kIOHIDOptionsTypeNone))
                let result=IOHIDDeviceOpen(device,IOOptionBits(kIOHIDOptionsTypeSeizeDevice))
                if result != kIOReturnSuccess { _=IOHIDDeviceOpen(device,IOOptionBits(kIOHIDOptionsTypeNone)) }
                return result
            }
            _=IOHIDDeviceClose(device,IOOptionBits(kIOHIDOptionsTypeSeizeDevice))
            return IOHIDDeviceOpen(device,IOOptionBits(kIOHIDOptionsTypeNone))
        } }
        if !bluetooth {
            endpoint.bluetoothAudio = { [weak self] in
                guard let link=self?.heldTwin(of:device) else { return nil }
                return { report in
                    guard let first=report.first else { return kIOReturnBadArgument }
                    return IOHIDDeviceSetReport(link,kIOHIDReportTypeOutput,CFIndex(first),report,report.count)
                }
            }
        }
        endpoint.subscribeInput = { [weak self] receive in self?.subscription(device,bluetooth:bluetooth)?.attach(receive) ?? {} }
        if bluetooth {
            endpoint.microphoneReports = { [weak self] receive in
                // Removing never makes a subscription for a device that already left.
                if receive == nil { self?.inputs[device]?.receiveMicrophone(nil) }
                else { self?.subscription(device,bluetooth:true)?.receiveMicrophone(receive) }
            }
        }
        return endpoint
    }
    private func subscription(_ device: IOHIDDevice, bluetooth: Bool) -> HIDInputSubscription? {
        if inputs[device]==nil {
            inputs[device]=HIDInputSubscription(device:device,bluetooth:bluetooth,minimum:inputBuffer,isMicrophone:isMicrophone)
        }
        return inputs[device]
    }
    func start(_ matched: @escaping (HIDEndpoint) -> Void, _ removed: @escaping (UInt64) -> Void) -> IOReturn {
        self.matched=matched; self.removed=removed
        let manager=IOHIDManagerCreate(kCFAllocatorDefault,IOOptionBits(kIOHIDOptionsTypeNone))
        self.manager=manager
        let matchers: [[String:Any]] = products.map {
            [kIOHIDVendorIDKey:vendor,kIOHIDProductIDKey:$0,kIOHIDDeviceUsagePageKey:usagePage,kIOHIDDeviceUsageKey:usage]
        }
        IOHIDManagerSetDeviceMatchingMultiple(manager,matchers as CFArray)
        let context=Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager,{ context,_,sender,device in
            guard let context else { return }
            let monitor=Unmanaged<SystemHIDMonitor>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.async {
                // A queued callback from a removed manager must not use a new registration.
                guard let active=monitor.manager,sender==Unmanaged.passUnretained(active).toOpaque() else {return}
                monitor.reconcileLinks()
                if !monitor.heldBack.contains(device) { monitor.matched?(monitor.endpoint(device)) }
            }
        },context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager,{ context,_,sender,device in
            guard let context else { return }
            let monitor=Unmanaged<SystemHIDMonitor>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.async {
                guard let active=monitor.manager,sender==Unmanaged.passUnretained(active).toOpaque() else {return}
                let id=monitor.id(device), wasHeld=monitor.heldBack.remove(device) != nil
                monitor.known[device]=nil; monitor.inputs[device]=nil; monitor.addresses[device]=nil
                if !wasHeld { monitor.removed?(id) }
                monitor.reconcileLinks(leaving:device)
            }
        },context)
        IOHIDManagerScheduleWithRunLoop(manager,HIDThread.shared.runLoop,CFRunLoopMode.commonModes.rawValue)
        return IOHIDManagerOpen(manager,IOOptionBits(kIOHIDOptionsTypeNone))
    }
    func scan() -> [HIDEndpoint] {
        guard manager != nil else { return [] }
        let devices=present
        return devices.subtracting(heldBack).subtracting(linksToHold(devices)).map(endpoint)
    }
    func stop() {
        matched=nil; removed=nil; known.removeAll(); inputs.removeAll(); addresses.removeAll(); heldBack.removeAll()
        guard let manager else { return }
        IOHIDManagerRegisterDeviceMatchingCallback(manager,nil,nil)
        IOHIDManagerRegisterDeviceRemovalCallback(manager,nil,nil)
        IOHIDManagerUnscheduleFromRunLoop(manager,HIDThread.shared.runLoop,CFRunLoopMode.commonModes.rawValue)
        IOHIDManagerClose(manager,IOOptionBits(kIOHIDOptionsTypeNone)); self.manager=nil
    }
    deinit { stop() }
}

