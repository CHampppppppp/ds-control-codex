import Foundation

/// Only these fixed constants may cross the stdout/stderr persistence boundary.
package enum AppLogEvent:String,CaseIterable {
    case started="应用已启动",stopped="应用正在退出"
    case voiceEnded="听写已结束",usageStopped="使用日志采集已停止"
    case ambiguous="连接身份不明确",connectionFault="连接输出故障"
    case configApplied="config_applied",configRejected="config_rejected"
    case refreshStarted="connection_refresh_started",refreshCompleted="connection_refresh_completed",refreshFailed="connection_refresh_failed"
    case uiUnavailable="ui_unavailable",uiFailed="ui_failed"
    case uncleanExit="上次未正常退出"
    case seizeLent="seize_lent_for_idle"
    case rhythmAgain="link_rhythm_reapplied",rhythmStuck="link_rhythm_stuck"
    case confirmRefused="physical_confirm_refused"
    /// The link to the other computer came up or went, and the controller's reports from there came late: the times to hold
    /// against the system's own network and Bluetooth logs.
    case hopLinked="hop_linked",hopLost="hop_lost",hopLate="hop_input_late"
    /// Windows: which microphone a recording of DS Control's own took, and that the USB microphone had holes in its sound.
    case recordController="record_from_controller",recordSystem="record_from_system",usbHoles="usb_microphone_holes"
    /// How late its sound was at the worst in one recording (milliseconds, at least), waited for or a hole.
    case usbLate25="usb_microphone_late_25",usbLate100="usb_microphone_late_100",usbLate250="usb_microphone_late_250"
    case usbLate500="usb_microphone_late_500",usbLate1000="usb_microphone_late_1000"
    package static func usbLate(_ seconds:Double)->AppLogEvent? {
        let steps:[(Double,AppLogEvent)]=[(1,.usbLate1000),(0.5,.usbLate500),(0.25,.usbLate250),(0.1,.usbLate100),(0.025,.usbLate25)]
        return steps.first(where:{seconds>=$0.0})?.1
    }
}

package struct AppOutputFilter {
    private var line:[UInt8]=[]
    private var oversized=false
    package init() {}
    package static let whitelist:[String:AppLogEvent] = [
        "○ 结束听写；语音快捷键释放流程已启动":.voiceEnded,
        "使用日志已停止或不可用；报告将标记不完整，控制继续运行。":.usageStopped,
        "使用日志初始化失败；无可验证采集数据，控制继续运行。":.usageStopped,
        "连接暂停：多台 DualSense 身份不明确；保留单一 GC 与 USB HID 后自动恢复":.ambiguous,
        "连接暂停：HID 写入或按键释放失败；仅保留释放责任，HID 故障需重新插线":.connectionFault,
        "● 独占让出给系统空闲计时":.seizeLent,
        "● 蓝牙节奏未生效，重新设置":.rhythmAgain,
        "蓝牙节奏仍慢，稍后再试":.rhythmStuck,
        "物理确认没通过；这次的报告已留下":.confirmRefused,
        "hop_linked":.hopLinked,"hop_lost":.hopLost,"hop_input_late":.hopLate,
        "record_from_controller":.recordController,"record_from_system":.recordSystem,"usb_microphone_holes":.usbHoles,
        "usb_microphone_late_25":.usbLate25,"usb_microphone_late_100":.usbLate100,"usb_microphone_late_250":.usbLate250,
        "usb_microphone_late_500":.usbLate500,"usb_microphone_late_1000":.usbLate1000]
    package mutating func consume(_ bytes:Data)->[AppLogEvent] {
        var events:[AppLogEvent]=[]
        for byte in bytes {
            if byte==10 {
                if !oversized {
                    if line.last==13 {line.removeLast()}
                    if let text=String(bytes:line,encoding:.utf8),let event=Self.whitelist[text] {events.append(event)}
                }
                line.removeAll(keepingCapacity:true);oversized=false
            } else if !oversized {
                if line.count<4096 {line.append(byte)} else {line.removeAll(keepingCapacity:true);oversized=true}
            }
        }
        return events
    }
}
