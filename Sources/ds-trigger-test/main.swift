// ds-trigger-test — 自适应扳机诊断程序
//
// 目的:搞清楚"二段阻尼"为什么没有生效。程序会
//   1. 记录手柄/框架的详细信息(profile 类型、能否拿到自适应扳机对象……)
//   2. 依次尝试多种扳机模式(关闭 / 连续阻力 / 武器二段 / 斜坡 / 振动)
//   3. 每种模式下记录:设置后读回的 mode/status、你扣扳机时的模拟量曲线
//   4. 让你用 ✕(有阻力)/ ○(没有阻力)回答主观感受
// 全部写入日志文件(默认 logs/trigger-test.log),可以直接把日志交给 Claude 分析。
//
// 用法(在项目根目录):
//   swift run ds-trigger-test              只测右扳机 R2
//   swift run ds-trigger-test --left       只测左扳机 L2
//   swift run ds-trigger-test --both       左右都测
//   swift run ds-trigger-test --regular    以"前台 App"身份运行(排查是否因为后台导致扳机指令被忽略)
//   swift run ds-trigger-test --hid        绕开 GameController,直接用 HID 输出报告控制扳机(仅 USB)
//   swift run ds-trigger-test --log path   指定日志路径
//
// 每一步:先"缓慢地把扳机扣到底,再松开"(约 5 秒),然后按 ✕ 或 ○ 回答有没有阻力。

import AppKit
import Foundation
import GameController
import IOKit
import IOKit.hid

setvbuf(stdout, nil, _IOLBF, 0)

// MARK: - 日志

let startTime = Date()
let args = Array(CommandLine.arguments.dropFirst())
func value(of flag: String) -> String? {
    if let i = args.firstIndex(of: flag), i + 1 < args.count { return args[i + 1] }
    return nil
}

let logURL = URL(fileURLWithPath: value(of: "--log") ?? "logs/trigger-test.log")
try? FileManager.default.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
FileManager.default.createFile(atPath: logURL.path, contents: nil)
let logHandle = try? FileHandle(forWritingTo: logURL)

func log(_ message: String) {
    let line = String(format: "[%6.2f] ", Date().timeIntervalSince(startTime)) + message
    print(line)
    if let data = (line + "\n").data(using: .utf8) {
        logHandle?.write(data)
        try? logHandle?.synchronize()
    }
}

// MARK: - 环境信息

log("=== ds-trigger-test 开始 ===")
log("macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
log("命令行参数: \(args)")
let regular = args.contains("--regular")
log("运行身份: \(regular ? "前台 App(regular)" : "后台辅助(accessory)")")

let app = NSApplication.shared
app.setActivationPolicy(regular ? .regular : .accessory)
if regular { app.activate(ignoringOtherApps: true) }

GCController.shouldMonitorBackgroundEvents = true

// MARK: - 测试步骤

enum Side: String { case right = "R2(右扳机)", left = "L2(左扳机)" }

struct Step {
    let name: String
    let apply: (Side, GCController) -> Void
}

// GameController 路线
func gc(_ body: @escaping (GCDualSenseAdaptiveTrigger) -> Void) -> (Side, GCController) -> Void {
    return { side, controller in
        if let t = triggerObject(controller, side) { body(t) }
    }
}

let gcSteps: [Step] = [
    Step(name: "0 关闭(基线,应该完全无阻力)", apply: gc { $0.setModeOff() }),
    Step(name: "1 连续阻力 feedback(start 0.10, strength 1.0)", apply: gc {
        $0.setModeFeedbackWithStartPosition(0.10, resistiveStrength: 1.0)
    }),
    Step(name: "2 武器二段 weapon(start 0.35, end 0.70, strength 0.8)", apply: gc {
        $0.setModeWeaponWithStartPosition(0.35, endPosition: 0.70, resistiveStrength: 0.8)
    }),
    Step(name: "3 武器二段 weapon(start 0.20, end 0.50, strength 1.0)", apply: gc {
        $0.setModeWeaponWithStartPosition(0.20, endPosition: 0.50, resistiveStrength: 1.0)
    }),
    Step(name: "4 斜坡阻力 slope(0.10→0.90, 强度 0.2→1.0)", apply: gc {
        $0.setModeSlopeFeedback(startPosition: 0.10, endPosition: 0.90, startStrength: 0.2, endStrength: 1.0)
    }),
    Step(name: "5 振动 vibration(start 0.10, amplitude 1.0, frequency 0.5)", apply: gc {
        $0.setModeVibrationWithStartPosition(0.10, amplitude: 1.0, frequency: 0.5)
    }),
]

// HID 直写路线(USB 输出报告 0x02,63 字节,偏移参照 Linux hid-playstation / nielk1 的扳机效果文档)
//   valid_flag0(report[1]) bit2=右扳机 bit3=左扳机
//   右扳机:模式 report[11],参数 report[12...21];左扳机:模式 report[22],参数 report[23...32]
var hidDevice: IOHIDDevice?
var hidManager: IOHIDManager?

func setupHID() {
    let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    let matchers: [[String: Any]] = [
        [kIOHIDVendorIDKey: 0x054C, kIOHIDProductIDKey: 0x0CE6],   // DualSense
        [kIOHIDVendorIDKey: 0x054C, kIOHIDProductIDKey: 0x0DF2],   // DualSense Edge
    ]
    IOHIDManagerSetDeviceMatchingMultiple(manager, matchers as CFArray)
    IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
    let r = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
    hidManager = manager
    log("HID 管理器打开: 0x\(String(UInt32(bitPattern: r), radix: 16))")
    if let set = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>, let d = set.first {
        hidDevice = d
        let transport = IOHIDDeviceGetProperty(d, kIOHIDTransportKey as CFString) as? String ?? "?"
        let pid = IOHIDDeviceGetProperty(d, kIOHIDProductIDKey as CFString) as? Int ?? 0
        log("HID 找到 DualSense: 连接方式=\(transport) pid=0x\(String(pid, radix: 16))")
        if transport.lowercased().contains("bluetooth") {
            log("⚠️ 当前是蓝牙连接,本测试用的是 USB 报告格式,可能无效。请用 USB 线连接后重试")
        }
    } else {
        log("HID 没找到 DualSense")
    }
}

func sendTrigger(_ side: Side, mode: UInt8, params: [UInt8]) {
    guard let device = hidDevice else { log("HID 设备不可用"); return }
    var report = [UInt8](repeating: 0, count: 63)
    report[0] = 0x02
    let modeIndex: Int
    if side == .right { report[1] |= 0x04; modeIndex = 11 } else { report[1] |= 0x08; modeIndex = 22 }
    report[modeIndex] = mode
    for (i, b) in params.prefix(10).enumerated() { report[modeIndex + 1 + i] = b }
    let r = IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 2, report, report.count)
    log("HID 发送 \(side.rawValue) mode=0x\(String(mode, radix: 16)) params=\(params) → 返回 0x\(String(UInt32(bitPattern: r), radix: 16))")
}

/// Weapon(0x25):二段,start∈[2,7],end∈[start+1,8],strength∈[1,8]
func weaponParams(start: Int, end: Int, strength: Int) -> [UInt8] {
    let zones: UInt16 = (1 << UInt16(start)) | (1 << UInt16(end))
    return [UInt8(zones & 0xFF), UInt8(zones >> 8), UInt8(strength - 1)]
}

func hid(mode: UInt8, params: [UInt8]) -> (Side, GCController) -> Void {
    return { side, _ in sendTrigger(side, mode: mode, params: params) }
}

let hidSteps: [Step] = [
    Step(name: "H0 关闭(基线)", apply: hid(mode: 0x00, params: [])),
    Step(name: "H1 Rigid 连续硬阻力(start 0x30, force 0xFF)", apply: hid(mode: 0x01, params: [0x30, 0xFF])),
    Step(name: "H2 Weapon 二段(zones 3→6, strength 8)", apply: hid(mode: 0x25, params: weaponParams(start: 3, end: 6, strength: 8))),
    Step(name: "H3 Weapon 二段(zones 2→5, strength 8)", apply: hid(mode: 0x25, params: weaponParams(start: 2, end: 5, strength: 8))),
    Step(name: "H4 Pulse 脉冲(start 0x20, amplitude 0xFF)", apply: hid(mode: 0x02, params: [0x20, 0xFF])),
]

let useHIDPath = args.contains("--hid")
let steps = useHIDPath ? hidSteps : gcSteps

var jobs: [(Side, Step)] = []
if args.contains("--both") {
    for step in steps { jobs.append((.right, step)); jobs.append((.left, step)) }
} else if args.contains("--left") {
    for step in steps { jobs.append((.left, step)) }
} else {
    for step in steps { jobs.append((.right, step)) }
}

// MARK: - 运行

var answer: String?
var summaries: [String] = []

func triggerObject(_ controller: GCController, _ side: Side) -> GCDualSenseAdaptiveTrigger? {
    let ds = (controller.physicalInputProfile as? GCDualSenseGamepad) ?? (controller.extendedGamepad as? GCDualSenseGamepad)
    guard let ds else { return nil }
    return side == .right ? ds.rightTrigger : ds.leftTrigger
}

func describeController(_ controller: GCController) {
    log("--- 手柄信息 ---")
    log("vendorName=\(controller.vendorName ?? "nil") productCategory=\(controller.productCategory)")
    log("physicalInputProfile 类型 = \(type(of: controller.physicalInputProfile))")
    log("extendedGamepad 类型 = \(controller.extendedGamepad.map { "\(type(of: $0))" } ?? "nil")")
    log("physicalInputProfile as? GCDualSenseGamepad = \(controller.physicalInputProfile is GCDualSenseGamepad)")
    log("extendedGamepad as? GCDualSenseGamepad = \(controller.extendedGamepad is GCDualSenseGamepad)")
    log("light=\(controller.light != nil) haptics=\(controller.haptics != nil) motion=\(controller.motion != nil)")
    log("isAttachedToDevice=\(controller.isAttachedToDevice)")
    for side in [Side.right, Side.left] {
        if let t = triggerObject(controller, side) {
            log("\(side.rawValue) 自适应扳机对象: 有  初始 mode=\(t.mode.rawValue) status=\(t.status.rawValue)")
        } else {
            log("\(side.rawValue) 自适应扳机对象: 无  ⚠️ 这就是阻尼不生效的可能原因")
        }
    }
}

func runJob(_ index: Int, controller: GCController) {
    guard index < jobs.count else { return finish(controller) }
    let (side, step) = jobs[index]
    log("")
    log("######## 步骤 \(index + 1)/\(jobs.count)  \(side.rawValue)  \(step.name)")

    let trigger = triggerObject(controller, side)    // 仅用于读回 mode/status(HID 路线也读,看 GC 是否感知)
    func readback() -> String { trigger.map { "mode=\($0.mode.rawValue) status=\($0.status.rawValue)" } ?? "(无对象)" }

    // 1) 设置模式并读回
    log("设置前 \(readback())")
    step.apply(side, controller)
    log("设置后(立刻) \(readback())")

    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
        log("设置后(0.2s) \(readback())")
    }

    print("")
    print(">>> 请在 5 秒内,缓慢地把 \(side.rawValue) 扣到底,再松开 <<<")
    print("")
    log("请缓慢扣 \(side.rawValue) 到底再松开(5 秒采样中)")

    // 2) 采样模拟量
    guard let pad = controller.extendedGamepad else { return runJob(index + 1, controller: controller) }
    let button = side == .right ? pad.rightTrigger : pad.leftTrigger
    var maxValue: Float = 0
    var firstMove: Date?
    var crossed: [Float: TimeInterval] = [:]
    var lastStatus = trigger?.status.rawValue ?? 0
    var lastLogged: Float = -1
    let thresholds: [Float] = [0.3, 0.5, 0.7, 0.9]
    let sampleStart = Date()

    let timer = Timer.scheduledTimer(withTimeInterval: 0.02, repeats: true) { _ in
        let v = button.value
        maxValue = max(maxValue, v)
        if v > 0.05, firstMove == nil { firstMove = Date() }
        if let fm = firstMove {
            for th in thresholds where v >= th && crossed[th] == nil {
                crossed[th] = Date().timeIntervalSince(fm)
            }
        }
        if abs(v - lastLogged) >= 0.05 {          // 值变化超过 0.05 才记一行
            lastLogged = v
            log(String(format: "  值=%.2f  status=%d", v, trigger?.status.rawValue ?? -1))
        }
        if let trigger, trigger.status.rawValue != lastStatus {
            lastStatus = trigger.status.rawValue
            log("  status 变化 → \(lastStatus)(值=\(String(format: "%.2f", v)))")
        }
    }

    DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) {
        timer.invalidate()
        let t = thresholds.map { th in crossed[th].map { String(format: "%.2fs", $0) } ?? "—" }
        let summary = String(format: "最大值=%.2f  从动到 0.3/0.5/0.7/0.9 分别用时: %@", maxValue, t.joined(separator: " / "))
        log("采样结束。" + summary)
        log("采样结束时 \(readback())  (采样耗时 \(String(format: "%.1f", Date().timeIntervalSince(sampleStart)))s)")

        // 3) 询问主观感受
        answer = nil
        print("")
        print(">>> 刚才有感觉到阻力吗?按 ✕ = 有阻力,○ = 没有阻力(6 秒内)<<<")
        print("")
        log("等待回答:✕=有阻力 ○=没有阻力")
        pad.buttonA.pressedChangedHandler = { _, _, p in if p, answer == nil { answer = "有阻力" } }
        pad.buttonB.pressedChangedHandler = { _, _, p in if p, answer == nil { answer = "没有阻力" } }

        DispatchQueue.main.asyncAfter(deadline: .now() + 6.0) {
            pad.buttonA.pressedChangedHandler = nil
            pad.buttonB.pressedChangedHandler = nil
            let a = answer ?? "未回答"
            log("主观回答: \(a)")
            summaries.append("\(side.rawValue) | \(step.name) | \(summary) | 回答:\(a)")
            if useHIDPath { sendTrigger(side, mode: 0x00, params: []) } else { trigger?.setModeOff() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { runJob(index + 1, controller: controller) }
        }
    }
}

func finish(_ controller: GCController) {
    for side in [Side.right, Side.left] {
        triggerObject(controller, side)?.setModeOff()
        if useHIDPath { sendTrigger(side, mode: 0x00, params: []) }
    }
    log("")
    log("=========== 汇总 ===========")
    for s in summaries { log(s) }
    log("=== 结束。日志文件: \(logURL.path) ===")
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { exit(0) }
}

// MARK: - 启动:等手柄

var started = false
func begin(_ controller: GCController) {
    guard !started else { return }
    started = true
    describeController(controller)
    if useHIDPath { setupHID() }
    if triggerObject(controller, .right) == nil && triggerObject(controller, .left) == nil {
        log("结论:根本拿不到自适应扳机对象,后续测试无意义。请把本日志交给 Claude。")
        finish(controller)
        return
    }
    print("")
    print("即将开始,共 \(jobs.count) 步。每步先扣扳机,再回答有无阻力。")
    DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { runJob(0, controller: controller) }
}

NotificationCenter.default.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { note in
    if let c = note.object as? GCController { begin(c) }
}
if let c = GCController.controllers().first { begin(c) }
GCController.startWirelessControllerDiscovery { }

DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
    if !started {
        log("10 秒内没有发现手柄,退出。")
        exit(1)
    }
}

log("等待手柄连接……")
app.run()
