// ds-probe — 手柄可见性诊断
//
// 要回答的问题:手柄"看不到"到底卡在哪一层?
//   层 1  USB/蓝牙 → IOHIDManager(系统底层,需要"输入监控"权限)
//   层 2  GameController 框架(GCController,Apple 官方手柄接口)
//   层 3  App 在后台时是否还能收到输入(shouldMonitorBackgroundEvents)
//
// 用法:  swift run ds-probe [--duration 15] [--request-permission]
//        运行期间按手柄按键;再切到别的 App(比如"游戏"App)继续按,看后台是否收得到。

import AppKit
import Foundation
import GameController
import IOKit
import IOKit.hid

setvbuf(stdout, nil, _IOLBF, 0)

// MARK: - 参数与日志

let startTime = Date()
let args = Array(CommandLine.arguments.dropFirst())
let requestPermission = args.contains("--request-permission")
var duration: Double? = nil
if let i = args.firstIndex(of: "--duration"), i + 1 < args.count {
    duration = Double(args[i + 1])
}

func say(_ message: String) {
    let t = Date().timeIntervalSince(startTime)
    print(String(format: "[%6.2fs] ", t) + message)
}

func frontApp() -> String {
    NSWorkspace.shared.frontmostApplication?.localizedName ?? "?"
}

// MARK: - 层 0:权限

func accessName(_ a: IOHIDAccessType) -> String {
    switch a {
    case kIOHIDAccessTypeGranted: return "已授权"
    case kIOHIDAccessTypeDenied: return "已拒绝(去 系统设置 → 隐私与安全性 → 输入监控,给运行本程序的终端打开)"
    case kIOHIDAccessTypeUnknown: return "未决定"
    default: return "未知(\(a.rawValue))"
    }
}

say("macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
say("输入监控权限: \(accessName(IOHIDCheckAccess(kIOHIDRequestTypeListenEvent)))")
if requestPermission {
    let granted = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
    say("已请求输入监控权限,结果: \(granted)")
}

// MARK: - 层 1:HID

var hidDevices = 0
var hidSonyOrGamepad = [String]()

let hidManager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
var hidTouchState: [UInt: (String, Date)] = [:]
let matchers: [[String: Any]] = [
    [kIOHIDDeviceUsagePageKey: 0x01, kIOHIDDeviceUsageKey: 0x05],  // Generic Desktop / GamePad
    [kIOHIDDeviceUsagePageKey: 0x01, kIOHIDDeviceUsageKey: 0x04],  // Generic Desktop / Joystick
    [kIOHIDVendorIDKey: 0x054C],                                    // Sony
]
IOHIDManagerSetDeviceMatchingMultiple(hidManager, matchers as CFArray)

func hidProp(_ device: IOHIDDevice, _ key: String) -> Any? {
    IOHIDDeviceGetProperty(device, key as CFString)
}

func describe(_ device: IOHIDDevice) -> String {
    let name = hidProp(device, kIOHIDProductKey) as? String ?? "?"
    let vid = hidProp(device, kIOHIDVendorIDKey) as? Int ?? 0
    let pid = hidProp(device, kIOHIDProductIDKey) as? Int ?? 0
    let transport = hidProp(device, kIOHIDTransportKey) as? String ?? "?"
    let page = hidProp(device, kIOHIDPrimaryUsagePageKey) as? Int ?? 0
    let usage = hidProp(device, kIOHIDPrimaryUsageKey) as? Int ?? 0
    return String(format: "%@  vid=0x%04X pid=0x%04X 连接=%@ usage=%d/%d", name, vid, pid, transport, page, usage)
}

IOHIDManagerRegisterDeviceMatchingCallback(hidManager, { _, _, _, device in
    hidDevices += 1
    let text = describe(device)
    hidSonyOrGamepad.append(text)
    say("HID  + \(text)")
}, nil)

IOHIDManagerRegisterDeviceRemovalCallback(hidManager, { _, _, _, device in
    hidDevices -= 1
    say("HID  - \(describe(device))")
}, nil)

// Diagnostic only: the report metadata and prefix remain visible, so a real USB capture
// can confirm the explicit 64-byte/63-byte layouts without inferring contact from (0,0).
IOHIDManagerRegisterInputReportCallback(hidManager, { _, result, sender, type, reportID, report, count in
    guard type == kIOHIDReportTypeInput, count >= 0, count <= 4096 else { return }
    let key=sender.map { UInt(bitPattern:$0) } ?? 0
    let bytes=Array(UnsafeBufferPointer(start:report,count:count))
    var identity="id=\(reportID) len=\(count) result=\(result)", details=""
    if reportID == 1, result == kIOReturnSuccess,
       count == 63 || (count == 64 && bytes.first == 1) {
        let offset=count == 64 ? 33:32
        for slot in 0..<2 {
            let i=offset+4*slot, active=bytes[i]&0x80 == 0, id=bytes[i]&0x7f
            identity += " [\(slot)]active=\(active) id=\(id)"
            if active {
                let x=Int(bytes[i+1]) | Int(bytes[i+2]&15)<<8
                let y=Int(bytes[i+2]>>4) | Int(bytes[i+3])<<4
                details += " [\(slot)]x=\(x) y=\(y)"
            }
        }
    }
    let now=Date()
    if let old=hidTouchState[key],old.0==identity,now.timeIntervalSince(old.1)<0.1 { return }
    if hidTouchState.count >= 16, hidTouchState[key] == nil { hidTouchState.removeAll() }
    hidTouchState[key]=(identity,now)
    let prefix=bytes.prefix(4).map { String(format:"%02X",$0) }.joined(separator:" ")
    say("HID  触点候选 \(identity) prefix=[\(prefix)]\(details)（需核对USB DualSense来源）")
}, nil)

IOHIDManagerScheduleWithRunLoop(hidManager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
let openResult = IOHIDManagerOpen(hidManager, IOOptionBits(kIOHIDOptionsTypeNone))
let openHex = String(UInt32(bitPattern: openResult), radix: 16, uppercase: true)
if openResult == kIOReturnSuccess {
    say("HID  管理器已打开")
} else {
    say("HID  管理器打开失败 0x\(openHex)(0xE00002E2 通常表示没有输入监控权限)")
}

// MARK: - 层 2 / 3:GameController

GCController.shouldMonitorBackgroundEvents = true
say("GC   shouldMonitorBackgroundEvents = \(GCController.shouldMonitorBackgroundEvents)")
say("GC   启动时 controllers 数量 = \(GCController.controllers().count)")

var gcSeen = 0
var inputEvents = 0
var backgroundInputEvents = 0
var lastPrint = [String: Date]()
var lastPressed = [String: Bool]()

func label(of element: GCControllerElement) -> String {
    element.localizedName ?? element.aliases.sorted().joined(separator: "/")
}

func attach(_ controller: GCController) {
    gcSeen += 1
    let profile: String
    if controller.extendedGamepad is GCDualSenseGamepad {
        profile = "GCDualSenseGamepad"
    } else if controller.extendedGamepad != nil {
        profile = "GCExtendedGamepad"
    } else {
        profile = "其他"
    }
    say("GC   + \(controller.vendorName ?? "?")  类别=\(controller.productCategory)  profile=\(profile)")
    say("GC     灯条=\(controller.light != nil)  震动=\(controller.haptics != nil)  体感=\(controller.motion != nil)")
    if let battery = controller.battery {
        say(String(format: "GC     电量 %.0f%%", battery.batteryLevel * 100))
    }

    // 被系统手势占用的按键,App 默认收不到(例如 PS 键 / Create 键)
    for element in controller.physicalInputProfile.allElements where element.isBoundToSystemGesture {
        say("GC     系统占用: \(label(of: element))")
    }

    let handler: (GCControllerElement) -> Void = { element in
        inputEvents += 1
        let front = frontApp()
        if front != "Terminal" && front != "iTerm2" && front != "ghostty" && front != "Warp" {
            backgroundInputEvents += 1
        }
        let name = label(of: element)

        if let button = element as? GCControllerButtonInput {
            let changed = lastPressed[name] != button.isPressed
            lastPressed[name] = button.isPressed
            let now = Date()
            if !changed, let last = lastPrint[name], now.timeIntervalSince(last) < 0.25 { return }
            lastPrint[name] = now
            say(String(format: "IN   按键 %@ 值=%.2f 按下=%@  (前台: %@)",
                       name, button.value, button.isPressed ? "是" : "否", front))
            return
        }

        let now = Date()
        if let last = lastPrint[name], now.timeIntervalSince(last) < 0.25 { return }
        lastPrint[name] = now
        if let pad = element as? GCControllerDirectionPad {
            say(String(format: "IN   %@ x=%.2f y=%.2f  (前台: %@)", name, pad.xAxis.value, pad.yAxis.value, front))
        } else {
            say("IN   \(name)  (前台: \(front))")
        }
    }

    // GCPhysicalInputProfile 没有统一的 valueChangedHandler,
    // 优先用 extendedGamepad 的;否则给每个按键/方向盘单独挂。
    if let pad = controller.extendedGamepad {
        pad.valueChangedHandler = { _, element in handler(element) }
        if let dual=pad as? GCDualSenseGamepad {
            for (name,touch) in [("primary",dual.touchpadPrimary),("secondary",dual.touchpadSecondary)] {
                touch.valueChangedHandler = { _,x,y in
                    say("GC   touchpad \(name) x=\(x) y=\(y)（active/ID未由此接口提供；非物理按下）")
                }
            }
        }
    } else {
        for button in controller.physicalInputProfile.buttons.values {
            button.valueChangedHandler = { b, _, _ in handler(b) }
        }
        for dpad in controller.physicalInputProfile.dpads.values {
            dpad.valueChangedHandler = { d, _, _ in handler(d) }
        }
    }
}

NotificationCenter.default.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { note in
    if let controller = note.object as? GCController { attach(controller) }
}
NotificationCenter.default.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main) { note in
    if let controller = note.object as? GCController {
        say("GC   - \(controller.vendorName ?? "?")")
    }
}
for controller in GCController.controllers() { attach(controller) }
GCController.startWirelessControllerDiscovery { say("GC   无线发现结束") }

// MARK: - 收尾与结论

func verdict() {
    print("")
    say("========== 结论 ==========")
    say("HID 层看到的设备: \(hidSonyOrGamepad.count)")
    say("GameController 看到的手柄: \(GCController.controllers().count)")
    say("收到的输入事件: \(inputEvents)(其中前台不是终端时: \(backgroundInputEvents))")

    let hid = hidSonyOrGamepad.count
    let gc = GCController.controllers().count
    if hid == 0 && gc == 0 {
        say("→ 系统底层没有枚举到手柄。查线材(换一根能传数据的 USB-C 线)、换口、重新插拔;")
        say("  如果 HID 管理器打开失败,先给终端打开 输入监控 权限再重试。")
    } else if hid > 0 && gc == 0 {
        say("→ HID 层看得到,但 GameController 看不到。可能被其他程序独占,或本进程不是正常 App(尝试 --request-permission、关闭占用手柄的程序)。")
    } else if gc > 0 && inputEvents == 0 {
        say("→ 手柄能被枚举,但没收到输入。你按键了吗?如果按了,说明输入被系统(游戏 App / 游戏叠层)接管。")
    } else if gc > 0 && backgroundInputEvents == 0 && inputEvents > 0 {
        say("→ 前台是终端时收得到;切到别的 App 后没有事件。后台输入受限,需要做成正式 .app 并授权。")
    } else {
        say("→ 手柄在 HID、GameController、后台输入三层都正常。")
    }
}

if let duration {
    DispatchQueue.main.asyncAfter(deadline: .now() + duration) {
        verdict()
        exit(0)
    }
}

signal(SIGINT, SIG_IGN)
let sigint = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
sigint.setEventHandler {
    verdict()
    exit(0)
}
sigint.resume()

Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in
    if GCController.controllers().isEmpty {
        say("…仍未看到 GameController 手柄(HID 层设备数: \(hidSonyOrGamepad.count))")
    }
}

say("监听中。按手柄按键;想测后台,切到别的 App 再按。Ctrl+C 结束并出结论。")

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
app.run()
