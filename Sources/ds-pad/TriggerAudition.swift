import Foundation
import IOKit
import IOKit.hid
import Darwin

struct TriggerAuditionOptions {
    enum Side: String { case left="l2", right="r2" }
    let list: Bool, preset: String, side: Side
    init(arguments:[String]) throws {
        var seen=Set<String>(), list=false, preset="audition-soft-resistance", side=Side.right
        var index=0
        while index < arguments.count {
            let flag=arguments[index]
            guard seen.insert(flag).inserted else { throw HapticError(L10n.t("app.triggerAudition.duplicateFlag.error", ["flag": flag])) }
            switch flag {
            case "--trigger-audition": break
            case "--list": list=true
            case "--preset", "--side":
                index += 1
                guard index < arguments.count, !arguments[index].hasPrefix("--") else {
                    throw HapticError(L10n.t("app.triggerAudition.flagValue.error", ["flag": flag]))
                }
                if flag == "--preset" { preset=arguments[index] }
                else {
                    guard let value=Side(rawValue:arguments[index]) else { throw HapticError(L10n.t("app.triggerAudition.side.error")) }
                    side=value
                }
            default: throw HapticError(L10n.t("app.triggerAudition.unknownFlag.error", ["flag": flag]))
            }
            index += 1
        }
        guard seen.contains("--trigger-audition") else { throw HapticError(L10n.t("app.triggerAudition.missingFlag.error")) }
        self.list=list; self.preset=preset; self.side=side
    }
}

private struct AuditionButtons {
    var left=false, right=false, l1=false, r1=false, circle=false
    static func decode(_ report:HIDInputReport) throws -> Self? {
        guard report.type == .input,report.reportID == 1 else { return nil }
        guard report.result == kIOReturnSuccess else { throw HapticError(L10n.t("app.triggerAudition.hidInput.error", ["result": report.result])) }
        let offset:Int
        if report.bytes.count == 64, report.bytes[0] == 1 { offset=8 }
        else if report.bytes.count == 63 { offset=7 }
        else { throw HapticError(L10n.t("app.triggerAudition.layout.error")) }
        let buttons=report.bytes[offset], shoulders=report.bytes[offset+1], hat=buttons & 15
        guard hat <= 8 else { throw HapticError(L10n.t("app.triggerAudition.hat.error")) }
        return .init(left:(5...7).contains(hat),right:(1...3).contains(hat),
                     l1:shoulders & 1 != 0,r1:shoulders & 2 != 0,circle:buttons & 0x20 != 0)
    }
}

/// An independent main-runloop owner. Never enters office, lights or safety arbitration.
final class TriggerAuditionSession {
    private let system:HIDSystem, presets:[HapticPreset]
    private let notice:(String)->Void, ended:(Int32)->Void
    private var index:Int, side:TriggerAuditionOptions.Side
    private var endpoints:[UInt64:HIDEndpoint]=[:], selected:HIDEndpoint?
    private var cancelInput:(()->Void)?
    private var previous=AuditionButtons()
    private var started=false, discovering=false, finished=false

    init(options:TriggerAuditionOptions, system:HIDSystem, catalog:HapticPresets = .builtIn,
         notice:@escaping(String)->Void = {print($0)}, ended:@escaping(Int32)->Void) throws {
        let presets=try TriggerAuditionCLI.triggerPresets(catalog)
        guard let index=presets.firstIndex(where:{$0.name == options.preset}) else {
            throw HapticError(L10n.t("app.triggerAudition.unknownPreset.error", ["preset": options.preset]))
        }
        self.presets=presets; self.index=index; side=options.side; self.system=system
        self.notice=notice; self.ended=ended
    }

    func start() {
        guard !started,!finished else { return }; started=true; discovering=true
        let result=system.start({ [weak self] endpoint in
            guard let self,!self.finished,endpoint.eligible,endpoint.link == .usb,self.endpoints[endpoint.id] == nil else { return }
            self.endpoints[endpoint.id]=endpoint
            if !self.discovering { self.reconcile() }
        },{ [weak self] id in
            guard let self,!self.finished,self.endpoints.removeValue(forKey:id) != nil else { return }
            if self.selected?.id == id { self.finish(L10n.t("app.triggerAudition.disconnected.error"),failure:true) }
        })
        guard !finished else { return }
        guard result == kIOReturnSuccess else { finish(L10n.t("app.triggerAudition.hidStart.error", ["result": result]),failure:true); return }
        for endpoint in system.scan() where endpoint.eligible && endpoint.link == .usb && endpoints[endpoint.id] == nil { endpoints[endpoint.id]=endpoint }
        discovering=false; reconcile()
    }

    private func reconcile() {
        guard !finished else { return }
        guard endpoints.count <= 1 else { finish(L10n.t("app.triggerAudition.ambiguous.error"),failure:true); return }
        guard selected == nil, let endpoint=endpoints.values.first else { return }
        guard let subscribe=endpoint.subscribeInput else { finish(L10n.t("app.triggerAudition.subscribe.error"),failure:true); return }
        selected=endpoint
        guard send(Self.report()),apply() else { return }
        let cancel=subscribe { [weak self] report in self?.receive(report) }
        if finished { cancel() } else { cancelInput=cancel }
    }

    func timeout() {
        guard started,!finished,selected == nil else { return }
        finish(L10n.t("app.triggerAudition.timeout.error"),failure:true)
    }
    func stop() { finish(L10n.t("app.triggerAudition.exit.status"),failure:false) }

    private func receive(_ report:HIDInputReport) {
        guard !finished,selected != nil else { return }
        do {
            guard let buttons=try AuditionButtons.decode(report) else { return }
            let old=previous; previous=buttons
            if buttons.circle && !old.circle { stop(); return }
            var newSide=side, newIndex=index
            if buttons.l1 != buttons.r1 {
                if buttons.l1 && !old.l1 { newSide = .left }
                if buttons.r1 && !old.r1 { newSide = .right }
            }
            if buttons.left != buttons.right {
                if buttons.left && !old.left { newIndex=(index+presets.count-1)%presets.count }
                if buttons.right && !old.right { newIndex=(index+1)%presets.count }
            }
            guard newSide != side || newIndex != index else { return }
            if newSide != side, !send(Self.report()) { return }
            side=newSide; index=newIndex; _=apply()
        } catch { finish("\(error)",failure:true) }
    }

    @discardableResult private func apply() -> Bool {
        // Every catalog item is already validated by HapticPresets(json:).
        guard let block=presets[index].trigger?.bytes() else { finish(L10n.t("app.triggerAudition.noEffect.error"),failure:true); return false }
        guard send(Self.report(block: block,side:side)) else { return false }
        notice(TriggerAuditionCLI.describe(presets[index],index:index,count:presets.count,side:side))
        return true
    }
    private static func report(block:[UInt8]?=nil, side:TriggerAuditionOptions.Side = .right) -> [UInt8] {
        var report=[UInt8](repeating:0,count:63); report[0]=2; report[1]=0x0c
        if let block { report.replaceSubrange(side == .right ? 11...21:22...32,with:block) }
        return report
    }
    private func send(_ report:[UInt8]) -> Bool {
        guard !finished, let selected else { return false }
        let result=selected.write(report)
        guard result == kIOReturnSuccess else { finish(L10n.t("app.triggerAudition.hidWrite.error", ["result": result]),failure:true); return false }
        return true
    }
    private func finish(_ reason:String, failure:Bool) {
        guard !finished else { return }; finished=true
        var failed=failure
        notice(reason)
        if let selected {
            let result=selected.write(Self.report())
            if result == kIOReturnSuccess { notice(L10n.t("app.triggerAudition.offWritten.status")) }
            else { failed=true; notice(L10n.t("app.triggerAudition.cleanupFailed.error", ["result": result])) }
        } else { notice(L10n.t("app.triggerAudition.offNotNeeded.status")) }
        let cancel=cancelInput; cancelInput=nil; cancel?()
        selected=nil; endpoints.removeAll()
        if started { system.stop() }
        ended(failed ? 1:0)
    }
}

enum TriggerAuditionCLI {
    static let help="ds-pad --trigger-audition [--list] [--preset NAME] [--side l2|r2]"
    static func triggerPresets(_ catalog:HapticPresets) throws -> [HapticPreset] {
        try catalog.names.map { try catalog.preset(named:$0) }.filter { $0.trigger != nil }
    }
    static func describe(_ preset:HapticPreset,index:Int,count:Int,side:TriggerAuditionOptions.Side) -> String {
        L10n.t("app.triggerAudition.line.status", ["index": index+1, "count": count, "uppercased": side.rawValue.uppercased(), "name": preset.name, "feel": preset.feel, "purpose": preset.purpose])
    }
    static func run(arguments:[String],system:HIDSystem = .live(),notice:@escaping(String)->Void = {print($0)}) -> Int32 {
        let session:TriggerAuditionSession
        var result:Int32?
        do {
            let options=try TriggerAuditionOptions(arguments:arguments)
            let presets=try triggerPresets(.builtIn)
            guard presets.contains(where:{$0.name == options.preset}) else { throw HapticError(L10n.t("app.triggerAudition.unknownPreset.error", ["preset": options.preset])) }
            if options.list {
                for (index,preset) in presets.enumerated() { notice(describe(preset,index:index,count:presets.count,side:options.side)) }
                return 0
            }
            session=try TriggerAuditionSession(options:options,system:system,notice:notice,ended:{ code in
                result=code; CFRunLoopStop(CFRunLoopGetMain())
            })
        } catch { notice(L10n.t("app.triggerAudition.arguments.error", ["error": error, "help": help])); return 64 }
        notice(L10n.t("app.triggerAudition.intro.status"))
        notice(L10n.t("app.triggerAudition.controls.status"))
        let oldInt=signal(SIGINT,SIG_IGN), oldTerm=signal(SIGTERM,SIG_IGN)
        let interrupt=DispatchSource.makeSignalSource(signal:SIGINT,queue:.main)
        let terminate=DispatchSource.makeSignalSource(signal:SIGTERM,queue:.main)
        interrupt.setEventHandler { session.stop() }; terminate.setEventHandler { session.stop() }
        interrupt.resume(); terminate.resume()
        let timer=Timer.scheduledTimer(withTimeInterval:10,repeats:false) { _ in session.timeout() }
        defer {
            timer.invalidate(); interrupt.cancel(); terminate.cancel()
            signal(SIGINT,oldInt); signal(SIGTERM,oldTerm)
        }
        session.start()
        if result == nil { CFRunLoopRun() }
        return result ?? 1
    }
}
