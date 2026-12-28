import Foundation
import DSConfig



package struct HapticPreset: Decodable {
    package let name: String, feel: String, purpose: String
    package let trigger: HapticTrigger?
    package let pulses: [HapticPulse]
    package init(name: String, feel: String, purpose: String, trigger: HapticTrigger?, pulses: [HapticPulse]) {
        self.name = name; self.feel = feel; self.purpose = purpose; self.trigger = trigger; self.pulses = pulses
    }
    package func triggerBytes() throws -> [UInt8]? { trigger?.bytes() }
}

package struct HapticPresets {
    private let presets: [HapticPreset]
    package var names: [String] { presets.map(\.name) }
    package init(json: Data) throws {
        let parsed=try JSONDecoder().decode([HapticPreset].self,from:json)
        var seen=Set<String>()
        for p in parsed {
            guard !p.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
                  !p.feel.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
                  !p.purpose.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
                  seen.insert(p.name).inserted else { throw HapticError(L10n.t("app.hapticPresets.error1.error", ["name": p.name])) }
            var end=0.0
            for pulse in p.pulses {
                guard pulse.atMS.isFinite,pulse.durationMS.isFinite,pulse.atMS>=end,pulse.durationMS>0,
                      (pulse.atMS+pulse.durationMS).isFinite else { throw HapticError(L10n.t("app.hapticPresets.error2.error", ["name": p.name])) }
                end=pulse.atMS+pulse.durationMS
            }
        }
        presets=parsed
    }
    package func preset(named name:String) throws -> HapticPreset {
        guard let preset=presets.first(where:{$0.name==name}) else { throw HapticError(L10n.t("app.hapticPresets.error3.error", ["name": name])) }
        return preset
    }
    package static let builtIn: HapticPresets = {
        do { return try HapticPresets(json:Data(json.utf8)) }
        catch {
            print("⚠️ 内置触觉不可用: \(error)，停止普通提示；保留保险墙清理")
            return HapticPresets(presets:[])
        }
    }()
    private init(presets:[HapticPreset]) { self.presets=presets }
    // Original project timings/strengths; the licenses are in THIRD_PARTY_NOTICES.md.
    private static let json = #"""
    [
      {"name":"confirm-wall","feel":"确认墙","purpose":"既有保险墙","trigger":{"kind":"weapon","start":3,"end":6,"strength":8},"pulses":[]},
      {"name":"damped-wall","feel":"阻尼段落","purpose":"实验保险墙","trigger":{"kind":"multiPosition","strengths":[0,0,1,2,3,7,8,0,0,0]},"pulses":[]},
      {"name":"light-feedback","feel":"轻阻力","purpose":"后续交互预留","trigger":{"kind":"feedback","position":2,"strength":2},"pulses":[]},
      {"name":"click","feel":"咔哒","purpose":"后续边界提示预留","trigger":null,"pulses":[{"atMS":0,"durationMS":35,"strong":80,"weak":130}]},
      {"name":"recording-pulse","feel":"录音轻脉动","purpose":"当前录音R2提示","trigger":{"kind":"vibration","position":2,"amplitude":1,"frequencyHz":8},"pulses":[]},
      {"name":"speech-enter","feel":"语音开始","purpose":"独立语音流程开始","trigger":null,"pulses":[{"atMS":0,"durationMS":150,"strong":255,"weak":180}]},
      {"name":"speech-release","feel":"松开双短","purpose":"正常停止听写","trigger":null,"pulses":[{"atMS":0,"durationMS":40,"strong":210,"weak":140},{"atMS":100,"durationMS":40,"strong":210,"weak":140}]},
      {"name":"speech-estimated","feel":"预计完成","purpose":"输入预算后提示，不判断识别结果","trigger":null,"pulses":[{"atMS":0,"durationMS":20,"strong":70,"weak":90},{"atMS":90,"durationMS":35,"strong":110,"weak":130},{"atMS":180,"durationMS":60,"strong":150,"weak":160}]},
      {"name":"macro-texture","feel":"宏层纹理","purpose":"现有宏层进入","trigger":null,"pulses":[{"atMS":0,"durationMS":45,"strong":130,"weak":35},{"atMS":110,"durationMS":45,"strong":35,"weak":110}]},
      {"name":"tutorial-tick","feel":"答对轻点","purpose":"教程：一次练习成功","trigger":null,"pulses":[{"atMS":0,"durationMS":28,"strong":70,"weak":170}]},
      {"name":"tutorial-success","feel":"烟花：升空、炸开、左右散落","purpose":"教程：学会一项能力","trigger":null,"pulses":[{"atMS":0,"durationMS":60,"strong":0,"weak":40},{"atMS":60,"durationMS":60,"strong":0,"weak":75},{"atMS":120,"durationMS":60,"strong":0,"weak":115},{"atMS":180,"durationMS":60,"strong":0,"weak":160},{"atMS":240,"durationMS":50,"strong":0,"weak":210},{"atMS":340,"durationMS":110,"strong":255,"weak":255},{"atMS":500,"durationMS":25,"strong":0,"weak":170},{"atMS":570,"durationMS":25,"strong":150,"weak":0},{"atMS":650,"durationMS":25,"strong":0,"weak":130},{"atMS":740,"durationMS":25,"strong":110,"weak":0},{"atMS":840,"durationMS":25,"strong":0,"weak":90},{"atMS":950,"durationMS":25,"strong":60,"weak":0},{"atMS":1070,"durationMS":20,"strong":0,"weak":50}]},
      {"name":"tutorial-fail","feel":"摇头：左右左右","purpose":"教程：这一下不对","trigger":null,"pulses":[{"atMS":0,"durationMS":70,"strong":210,"weak":0},{"atMS":115,"durationMS":70,"strong":0,"weak":210},{"atMS":230,"durationMS":70,"strong":210,"weak":0},{"atMS":345,"durationMS":70,"strong":0,"weak":210}]},
      {"name":"tutorial-clear","feel":"三连烟花收尾","purpose":"教程：通过一关","trigger":null,"pulses":[{"atMS":0,"durationMS":70,"strong":0,"weak":60},{"atMS":70,"durationMS":70,"strong":0,"weak":120},{"atMS":140,"durationMS":70,"strong":0,"weak":190},{"atMS":260,"durationMS":100,"strong":230,"weak":230},{"atMS":400,"durationMS":25,"strong":0,"weak":150},{"atMS":460,"durationMS":25,"strong":130,"weak":0},{"atMS":560,"durationMS":60,"strong":0,"weak":90},{"atMS":620,"durationMS":60,"strong":0,"weak":170},{"atMS":740,"durationMS":110,"strong":255,"weak":200},{"atMS":890,"durationMS":25,"strong":160,"weak":0},{"atMS":950,"durationMS":25,"strong":0,"weak":140},{"atMS":1060,"durationMS":60,"strong":0,"weak":110},{"atMS":1120,"durationMS":60,"strong":0,"weak":200},{"atMS":1250,"durationMS":170,"strong":255,"weak":255},{"atMS":1440,"durationMS":30,"strong":0,"weak":190},{"atMS":1510,"durationMS":30,"strong":170,"weak":0},{"atMS":1590,"durationMS":30,"strong":0,"weak":140},{"atMS":1680,"durationMS":30,"strong":110,"weak":0},{"atMS":1780,"durationMS":30,"strong":0,"weak":90},{"atMS":1890,"durationMS":30,"strong":60,"weak":0},{"atMS":2010,"durationMS":25,"strong":0,"weak":45}]},
      {"name":"toggle-on","feel":"开启确认","purpose":"总开/摇杆保险开启","trigger":null,"pulses":[{"atMS":0,"durationMS":260,"strong":255,"weak":200}]},
      {"name":"toggle-off","feel":"关闭确认","purpose":"总关/摇杆保险关闭","trigger":null,"pulses":[{"atMS":0,"durationMS":120,"strong":230,"weak":150},{"atMS":210,"durationMS":120,"strong":230,"weak":150},{"atMS":420,"durationMS":120,"strong":230,"weak":150}]},
      {"name":"agent-done","feel":"完成双轻震","purpose":"外部脚本完成通知","trigger":null,"pulses":[{"atMS":0,"durationMS":13,"strong":204,"weak":51},{"atMS":13,"durationMS":17,"strong":204,"weak":77},{"atMS":30,"durationMS":13,"strong":179,"weak":77},{"atMS":220,"durationMS":30,"strong":230,"weak":26},{"atMS":255,"durationMS":30,"strong":255,"weak":0},{"atMS":1000,"durationMS":13,"strong":204,"weak":51},{"atMS":1013,"durationMS":17,"strong":204,"weak":77},{"atMS":1030,"durationMS":13,"strong":179,"weak":77},{"atMS":1220,"durationMS":30,"strong":230,"weak":26},{"atMS":1255,"durationMS":30,"strong":255,"weak":0},{"atMS":2000,"durationMS":13,"strong":204,"weak":51},{"atMS":2013,"durationMS":17,"strong":204,"weak":77},{"atMS":2030,"durationMS":13,"strong":179,"weak":77},{"atMS":2220,"durationMS":30,"strong":230,"weak":26},{"atMS":2255,"durationMS":30,"strong":255,"weak":0}]},
      {"name":"agent-approval","feel":"等待渐强","purpose":"外部脚本等待批准通知，最多三秒","trigger":null,"pulses":[{"atMS":35,"durationMS":30,"strong":82,"weak":173},{"atMS":430,"durationMS":30,"strong":128,"weak":128},{"atMS":720,"durationMS":30,"strong":145,"weak":110},{"atMS":930,"durationMS":30,"strong":176,"weak":79},{"atMS":1085,"durationMS":30,"strong":204,"weak":51},{"atMS":1242,"durationMS":30,"strong":211,"weak":34},{"atMS":1385,"durationMS":30,"strong":210,"weak":31},{"atMS":1544,"durationMS":30,"strong":210,"weak":31},{"atMS":1670,"durationMS":30,"strong":255,"weak":0}]},
      {"name":"agent-error","feel":"错误急促锯齿","purpose":"外部脚本错误通知","trigger":null,"pulses":[{"atMS":20,"durationMS":20,"strong":75,"weak":2},{"atMS":40,"durationMS":20,"strong":147,"weak":6},{"atMS":60,"durationMS":20,"strong":216,"weak":14},{"atMS":80,"durationMS":20,"strong":235,"weak":20},{"atMS":200,"durationMS":20,"strong":204,"weak":51},{"atMS":220,"durationMS":20,"strong":199,"weak":56},{"atMS":240,"durationMS":20,"strong":194,"weak":61},{"atMS":260,"durationMS":20,"strong":189,"weak":66},{"atMS":280,"durationMS":20,"strong":165,"weak":64},{"atMS":300,"durationMS":20,"strong":134,"weak":57},{"atMS":320,"durationMS":20,"strong":104,"weak":49},{"atMS":340,"durationMS":20,"strong":76,"weak":39},{"atMS":360,"durationMS":20,"strong":49,"weak":28},{"atMS":380,"durationMS":20,"strong":24,"weak":15}]},
      {"name":"pad-section-step","feel":"前段台阶，扣过去咔一下","purpose":"界面模式：L2 / R2 换小分页","trigger":{"kind":"weapon","start":2,"end":3,"strength":5},"pulses":[]},
      {"name":"pad-drawer-pull","feel":"拉抽屉，按到底才开","purpose":"界面模式：R2 拉开一张列表","trigger":{"kind":"weapon","start":3,"end":8,"strength":6},"pulses":[]},
      {"name":"audition-soft-resistance","feel":"全程轻阻力","purpose":"试听，尚未绑定功能","trigger":{"kind":"feedback","position":0,"strength":1},"pulses":[]},
      {"name":"audition-medium-resistance","feel":"全程中阻力","purpose":"试听，尚未绑定功能","trigger":{"kind":"feedback","position":0,"strength":4},"pulses":[]},
      {"name":"audition-heavy-resistance","feel":"全程重阻力","purpose":"试听，尚未绑定功能","trigger":{"kind":"feedback","position":0,"strength":7},"pulses":[]},
      {"name":"audition-early-wall","feel":"前段硬墙","purpose":"试听，尚未绑定功能","trigger":{"kind":"weapon","start":2,"end":3,"strength":7},"pulses":[]},
      {"name":"audition-middle-wall","feel":"中段硬墙","purpose":"试听，尚未绑定功能","trigger":{"kind":"weapon","start":4,"end":6,"strength":7},"pulses":[]},
      {"name":"audition-late-wall","feel":"后段硬墙","purpose":"试听，尚未绑定功能","trigger":{"kind":"weapon","start":6,"end":8,"strength":7},"pulses":[]},
      {"name":"audition-rising-ramp","feel":"渐强长坡","purpose":"试听，尚未绑定功能","trigger":{"kind":"slope","start":0,"end":9,"startStrength":1,"endStrength":8},"pulses":[]},
      {"name":"audition-falling-ramp","feel":"渐弱长坡","purpose":"试听，尚未绑定功能","trigger":{"kind":"slope","start":0,"end":9,"startStrength":8,"endStrength":1},"pulses":[]},
      {"name":"audition-slow-vibration","feel":"低频轻振","purpose":"试听，尚未绑定功能","trigger":{"kind":"vibration","position":1,"amplitude":3,"frequencyHz":8},"pulses":[]},
      {"name":"audition-vibration-15hz","feel":"15Hz中低频振动","purpose":"试听，尚未绑定功能","trigger":{"kind":"vibration","position":1,"amplitude":5,"frequencyHz":15},"pulses":[]},
      {"name":"audition-vibration-30hz","feel":"30Hz中频振动","purpose":"试听，尚未绑定功能","trigger":{"kind":"vibration","position":1,"amplitude":4,"frequencyHz":30},"pulses":[]},
      {"name":"audition-spring","feel":"逐段弹簧感","purpose":"试听，尚未绑定功能","trigger":{"kind":"multiPosition","strengths":[0,1,1,2,3,4,5,6,7,8]},"pulses":[]},
      {"name":"audition-detent","feel":"中段咔哒释放","purpose":"试听，尚未绑定功能","trigger":{"kind":"multiPosition","strengths":[0,0,0,2,7,1,0,0,0,0]},"pulses":[]},
      {"name":"audition-bow","feel":"拉弓回弹","purpose":"试听，尚未绑定功能","trigger":{"kind":"bow","start":1,"end":7,"strength":5,"snapForce":8},"pulses":[]},
      {"name":"audition-galloping-heartbeat","feel":"心跳感马蹄","purpose":"试听，尚未绑定功能","trigger":{"kind":"galloping","start":0,"end":9,"firstFoot":1,"secondFoot":3,"frequency":1},"pulses":[]},
      {"name":"audition-galloping-wide","feel":"宽脚位马蹄","purpose":"试听，尚未绑定功能","trigger":{"kind":"galloping","start":0,"end":9,"firstFoot":1,"secondFoot":5,"frequency":3},"pulses":[]},
      {"name":"audition-galloping","feel":"奔马节奏","purpose":"试听，尚未绑定功能","trigger":{"kind":"galloping","start":0,"end":9,"firstFoot":2,"secondFoot":3,"frequency":2},"pulses":[]},
      {"name":"audition-machine-slow","feel":"慢速哒哒","purpose":"试听，尚未绑定功能","trigger":{"kind":"machine","start":1,"end":9,"amplitudeA":7,"amplitudeB":7,"frequency":4,"period":1},"pulses":[]},
      {"name":"audition-machine","feel":"机枪感","purpose":"试听，尚未绑定功能","trigger":{"kind":"machine","start":1,"end":9,"amplitudeA":7,"amplitudeB":7,"frequency":9,"period":1},"pulses":[]}
    ]
    """#
}
