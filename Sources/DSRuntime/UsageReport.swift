// XP-312: the usage log's report, shared by every system (it was Sources/ds-pad/UsageReport.swift, moved unchanged
// but for the checksum, which is DSBase's SHA256).
import DSBase
import Foundation

package struct UsageOptions {
    package var report = false
    package var url = URL(fileURLWithPath: "logs/usage.jsonl")
    package var noApp = false
    package var shortMS = 30
    package var lowCount = 5
    package var help = false
    package init() {}
    package static let helpText = """
    使用日志：默认 logs/usage.jsonl（后台采集，不记录输入内容）。
      --usage-report          只读报告，不启动设备、麦克风或辅助功能提示
      --usage-log <path>      采集或报告文件；伴随 <文件名去扩展名>-sessions/ 必须一同保留
      --usage-no-app          关闭 App 采集，app 保留为空字符串
      --usage-short-ms <n>    疑似误触代理阈值，默认 30ms，严格小于；仅作用报告
      --usage-low-count <n>   低频次数阈值，默认 5，严格小于；仅作用报告
      --usage-help            显示本说明
    报告退出码：0=完整可验证，2=不完整或不可验证，64=参数错误。
    """
    package static func parse(_ arguments: [String]) throws -> UsageOptions {
        var result = UsageOptions()
        var index = 0
        while index < arguments.count {
            let flag = arguments[index]
            switch flag {
            case "--usage-report": result.report = true
            case "--usage-no-app": result.noApp = true
            case "--usage-help": result.help = true
            case "--usage-log", "--usage-short-ms", "--usage-low-count":
                guard index + 1 < arguments.count, !arguments[index + 1].hasPrefix("--") else { throw invalid(flag) }
                index += 1
                let value = arguments[index]
                if flag == "--usage-log" {
                    guard !value.isEmpty else { throw invalid(flag) }
                    result.url = URL(fileURLWithPath: value).standardizedFileURL
                } else {
                    guard let number = Int(value), number >= 0 else { throw invalid(flag) }
                    if flag == "--usage-short-ms" { result.shortMS = number } else { result.lowCount = number }
                }
            default:
                if flag.hasPrefix("--usage-") { throw invalid(flag) }
            }
            index += 1
        }
        return result
    }
    private static func invalid(_ flag: String) -> NSError {
        NSError(domain: "UsageOptions", code: 64, userInfo: [NSLocalizedDescriptionKey: "无效或缺失的日志参数：\(flag)"])
    }
}

package enum UsageReport {
    package struct Row {
        package var kind: String
        package var input: String
        package var layer: String
        package var app: String
        package var count = 0
        package var completeSamples = 0
        package var cancelled = 0
        package var pending = 0
        package var shortSamples = 0
        package var totalMS: Double = 0
        package var executed = 0
        package var actionCounts: [String:Int] = [:]
    }
    package struct Result {
        package var complete: Bool
        package var rows: [Row]
        package var text: String
        package var commandCounts: [String:Int] = [:]
        package var exitCode: Int32 { complete ? 0 : 2 }
    }
    private struct Pair {
        var id: String
        var key: String
        var slot: String
        var input: String
        var kind: String
        var device: String
        var executed: Bool
        var commandID:String? = nil
        var actions: Set<String> = []
    }
    private struct Aggregate {
        var rows: [String: Row] = [:]
        var active: [String: Pair] = [:]
        var recent: [String: Pair] = [:]
        var errors: Set<String> = []
        var shortMS: Int
        var commands:[String:Int] = [:]
        mutating func bad(_ reason: String) { if errors.count < 20 { errors.insert(reason) } }
        mutating func countAction(_ e: UsageEvent, pair: inout Pair) {
            guard e.executed, !e.cancelled,
                  ["confirm_return","shift_return","approve","pressure_scroll","return","tab","escape","space","dictation"].contains(e.action),
                  pair.actions.insert(e.action).inserted else { return }
            rows[pair.key]?.actionCounts[e.action,default:0] += 1
        }
        mutating func accept(_ e: UsageEvent) {
            let layers: Set<String> = ["base", "macro", "navigation_reserved", "disabled"]
            let sources: Set<String> = ["notification_cache", "disabled", "unavailable"]
            let actions: Set<String> = ["", "none", "unknown", "dictation", "space", "desktop_toggle", "sticks_toggle",
                "mouse_left", "mouse_right", "mouse_middle", "return", "backspace", "cmd_grave", "cmd_tab",
                "tab", "escape", "shift_tab", "arrow_up", "arrow_down", "arrow_left", "arrow_right", "command_insert",
                "macro_paste","macro_copy","macro_undo","macro_select_all","macro_redo","macro_find",
                "macro_interrupt","macro_search","macro_clear","macro_reset",
                "macro_cut","macro_save","macro_zoom_in","macro_zoom_out","symbol_slash","symbol_at","app_switch_begin",
                "app_switch_left","app_switch_right","app_switch_cancel","approve","pressure_scroll","confirm_return","shift_return",
                "navigation_activate_requested","navigation_up","navigation_down","navigation_left","navigation_right"]
            guard e.schema_version == 1, e.ts >= 0, layers.contains(e.layer), sources.contains(e.app_source),
                  e.app.count < 256, !e.app.contains(where: { $0.isWhitespace || $0.isNewline }),
                  e.app_source != "disabled" || e.app.isEmpty,
                  actions.contains(e.action), e.device_id.count < 128 else { bad("非法事件字段"); return }
            if e.action == "command_insert" {
                guard let id=e.command_id, UsageTracker.validCommandID(id), e.kind=="physical", e.input=="cross", e.executed,
                      e.event=="action" && e.phase=="action" && !e.cancelled || e.event=="release" && e.phase=="end" else {
                    bad("非法指令关联"); return
                }
            } else if e.command_id != nil { bad("旧动作夹带指令标识"); return }
            if e.action == "space",e.input != "touchpad" || e.kind != "physical" {bad("非法空格来源");return}
            if e.event == "layer" || e.event == "safety" { return }
            guard ["press", "release", "chord", "action"].contains(e.event),
                  ["physical", "chord"].contains(e.kind), !e.pair_id.isEmpty, e.pair_id.count < 256 else {
                bad("非法配对事件"); return
            }
            let members = e.input.split(separator: "+").map(String.init)
            if ["approve","confirm_return","pressure_scroll"].contains(e.action) {
                let valid=e.action != "pressure_scroll" ? ["r2","l1+r2"].contains(e.input):e.input == "r1"
                guard valid,e.command_id == nil else {bad("非法压力动作关联");return}
            }
            guard (e.kind == "physical" && members.count == 1 || e.kind == "chord" && members.count == 2),
                  members.allSatisfy({ UsageTracker.inputs.contains($0) }),
                  e.hold_ms == nil || e.hold_ms! >= 0 else { bad("非法输入或时长"); return }
            let key = [e.kind, e.input, e.layer, e.app].joined(separator: "\u{0}")
            let slot = [e.session_id, e.device_id, e.kind, e.input].joined(separator: "\u{0}")
            let identity = e.session_id + ":" + e.pair_id
            if e.event == "action" {
                guard e.executed, e.phase == "action", var p = active[identity] ?? recent[slot], p.id == identity,
                      p.slot == slot else { bad("动作没有对应配对"); return }
                if e.action=="command_insert" {
                    guard active[identity] != nil, !p.executed, p.commandID == nil, let id=e.command_id else {
                        bad("指令动作重复或配对过期"); return
                    }
                    p.commandID=id; commands[id,default:0] += 1
                }
                if !p.executed { rows[p.key]?.executed += 1; p.executed = true }
                countAction(e,pair:&p)
                if active[identity] != nil { active[identity] = p } else { recent[slot] = p }
                return
            }
            if e.phase == "begin" {
                guard !e.cancelled, e.hold_ms == nil, active[identity] == nil, recent[slot]?.id != identity,
                      !active.values.contains(where: { $0.slot == slot }), active.count < 100_000, rows.count < 100_000 else {
                    bad("重复或过多开始事件"); return
                }
                if rows[key] == nil { rows[key] = Row(kind: e.kind, input: e.input, layer: e.layer, app: e.app) }
                rows[key]?.count += 1; rows[key]?.pending += 1
                if e.executed { rows[key]?.executed += 1 }
                var p = Pair(id: identity, key: key, slot: slot, input: e.input, kind: e.kind,
                                        device: e.device_id, executed: e.executed)
                countAction(e,pair:&p)
                active[identity] = p
                recent[slot] = nil
            } else if e.phase == "end" {
                guard var p = active.removeValue(forKey: identity) else {
                    if e.command_id != nil { bad("指令结束没有对应成功配对"); return }
                    if e.cancelled, e.reason == "initial_held", e.hold_ms == nil {
                        if rows[key] == nil { rows[key] = Row(kind: e.kind, input: e.input, layer: e.layer, app: e.app) }
                        rows[key]?.cancelled += 1
                    } else { bad("结束事件没有对应开始"); }
                    return
                }
                guard p.slot == slot else { bad("配对身份不一致"); return }
                if p.commandID != nil || e.action=="command_insert" {
                    guard p.commandID != nil, e.command_id==p.commandID, e.action=="command_insert", e.executed else {
                        bad("指令结束关联不一致"); return
                    }
                }
                rows[p.key]?.pending -= 1
                if e.cancelled {
                    guard e.hold_ms == nil else { bad("取消带有伪造完整时长"); return }
                    rows[p.key]?.cancelled += 1
                } else if let hold = e.hold_ms {
                    rows[p.key]?.completeSamples += 1; rows[p.key]?.totalMS += Double(hold)
                    if hold < shortMS { rows[p.key]?.shortSamples += 1 }
                } else { bad("完整样本缺少时长") }
                if e.executed, !p.executed { rows[p.key]?.executed += 1; p.executed = true }
                countAction(e,pair:&p)
                if !e.cancelled { recent[slot] = p }
                if ["disconnect", "shutdown", "replacement"].contains(e.reason) {
                    recent = recent.filter { $0.value.device != e.device_id }
                }
            } else { bad("非法生命周期阶段") }
        }
    }
    package static func read(url: URL, shortMS: Int = 30, lowCount: Int = 5) -> Result {
        var aggregate = Aggregate(shortMS: shortMS)
        var manifests: [UsageManifest] = []
        let directory = UsageWriter.metadataDirectory(for: url)
        var guards: Set<String> = []
        do {
            for path in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
                if path.pathExtension == "open" { guards.insert(path.deletingPathExtension().lastPathComponent); continue }
                guard path.pathExtension == "json" else { continue }
                let data = try Data(contentsOf: path, options: .mappedIfSafe)
                guard data.count <= 65_536 else { aggregate.bad("会话元数据过大"); continue }
                let m = try JSONDecoder().decode(UsageManifest.self, from: data)
                guard m.schema_version == 1, UUID(uuidString: m.session_id) != nil,
                      m.session_id == path.deletingPathExtension().lastPathComponent,
                      !manifests.contains(where: { $0.session_id == m.session_id }) else {
                    aggregate.bad("非法或重复会话元数据"); continue
                }
                manifests.append(m)
            }
        } catch { aggregate.bad("缺失或损坏的会话元数据") }
        if manifests.isEmpty { aggregate.bad("无可验证采集数据") }
        for id in guards where !manifests.contains(where: { $0.session_id == id }) { aggregate.bad("有活动标记但缺会话元数据") }
        manifests.sort { ($0.start, $0.end ?? UInt64.max) < ($1.start, $1.end ?? UInt64.max) }
        var hashes = Array(repeating: DSBase.SHA256(), count: manifests.count)
        var counts = Array(repeating: 0, count: manifests.count)
        var position: UInt64 = 0
        var region = 0
        var buffer = Data()
        var discarding = false
        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            while let chunk = try handle.read(upToCount: 65_536), !chunk.isEmpty {
                for byte in chunk {
                    if !discarding { buffer.append(byte) }
                    if buffer.count > 65_536 { aggregate.bad("超长 JSONL 行"); buffer.removeAll(keepingCapacity: true); discarding = true }
                    position += 1
                    if byte != 10 { continue }
                    if discarding { discarding = false; continue }
                    let lineStart = position - UInt64(buffer.count)
                    while region + 1 < manifests.count, manifests[region + 1].start <= lineStart { region += 1 }
                    if region < manifests.count, lineStart >= manifests[region].start,
                       manifests[region].end == nil || position <= manifests[region].end! {
                        hashes[region].update(buffer)
                        do {
                            let event = try JSONDecoder().decode(UsageEvent.self, from: buffer)
                            counts[region] += 1
                            if event.seq != counts[region] || event.session_id != manifests[region].session_id { aggregate.bad("会话或序号不连续") }
                            aggregate.accept(event)
                        } catch { aggregate.bad("非法 JSONL 行") }
                    } else { aggregate.bad("日志区段缺少会话元数据") }
                    buffer.removeAll(keepingCapacity: true)
                }
            }
        } catch { aggregate.bad("日志缺失或不可读") }
        if !buffer.isEmpty || discarding { aggregate.bad("日志末行截断") }
        var expectedStart: UInt64 = 0
        for (index, m) in manifests.enumerated() {
            let regionEnd = m.end ?? (index + 1 < manifests.count ? manifests[index + 1].start : position)
            if m.start != expectedStart || regionEnd < m.start || regionEnd > position { aggregate.bad("日志区段缺口或重叠") }
            expectedStart = regionEnd
            let digest = DSBase.SHA256.hexadecimal(hashes[index].finalize())
            if m.status != "complete" || guards.contains(m.session_id) { aggregate.bad("进行中／中断的会话") }
            if m.status == "complete", m.end == nil || m.count != counts[index] || m.sha256 != digest { aggregate.bad("会话数量或摘要不一致") }
        }
        if expectedStart != position { aggregate.bad("日志区段未全部核验") }
        if !aggregate.active.isEmpty { aggregate.bad("存在未结束配对") }
        var rows = aggregate.rows.values.sorted { ($0.kind, $0.input, $0.layer, $0.app) < ($1.kind, $1.input, $1.layer, $1.app) }
        let complete = aggregate.errors.isEmpty
        if !complete { for index in rows.indices { rows[index].actionCounts = [:] } }
        var lines = [complete ? "完整可验证" : "不完整／不可验证：" + aggregate.errors.sorted().joined(separator: "；"),
            "疑似误触率：仅按短按时长估算，不能判断真实意图；阈值 <\(shortMS)ms。低频次数 <\(lowCount)。",
            "App 为捕获时最近已观察的前台 bundle id，激活边界可能滞后；空字符串表示采集关闭或标识不可得（见 app_source）。"]
        let actionNames=["confirm_return","shift_return","approve","pressure_scroll","return","tab","escape","space","dictation"]
        for kind in ["physical", "chord"] {
            let selected = rows.filter { $0.kind == kind }
            let total = selected.reduce(0) { $0 + $1.count }
            lines += [kind == "physical" ? "物理按键（独立分母 \(total)）" : "组合（独立分母 \(total)）",
                      "输入\t层\tApp\t次数\t占比\t完整\t取消\t未结束\t平均ms\t疑似误触率(分母)\t执行\t" + actionNames.joined(separator:"\t")]
            for row in selected {
                let share = total == 0 ? "N/A" : String(format: "%.2f%%", 100 * Double(row.count) / Double(total))
                let rate = row.completeSamples == 0 ? "N/A(0)" : String(format: "%.2f%%(%d)", 100 * Double(row.shortSamples) / Double(row.completeSamples), row.completeSamples)
                let average = row.completeSamples == 0 ? "N/A" : String(format: "%.2f", row.totalMS / Double(row.completeSamples))
                let low = row.count > 0 && row.count < lowCount ? " [低频]" : ""
                let actionColumns=actionNames.map { complete ? String(row.actionCounts[$0,default:0]):"未核实" }.joined(separator:"\t")
                lines.append("\(row.input)\t\(row.layer)\t\(row.app.isEmpty ? "(空)" : row.app)\t\(row.count)\t\(share)\t\(row.completeSamples)\t\(row.cancelled)\t\(row.pending)\t\(average)\t\(rate)\t已执行\(row.executed)/未执行或未知\(max(0, row.count - row.executed))\(low)\t\(actionColumns)")
            }
        }
        return Result(complete: complete, rows: rows, text: lines.joined(separator: "\n"),commandCounts:complete ? aggregate.commands:[:])
    }
}
