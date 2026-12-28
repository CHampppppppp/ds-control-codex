// Opt-in, bounded counters; no input contents or per-report storage.
// XP-312: shared by every system (it was Sources/ds-pad/HIDStats.swift). The session diagnostics it reports with and
// stops are the app's (`HIDStats.diagnostics`).
import DSConfig
import Foundation

package final class HIDStats {
    package enum Options:Equatable {
        case off,continuous,once(Double)
        package static func parse(_ arguments:[String]) throws -> Self {
            if let i=arguments.firstIndex(of:"--hid-stats-once") {
                guard arguments.indices.contains(i+1),let seconds=Double(arguments[i+1]),seconds.isFinite,seconds>0 else {
                    throw NSError(domain:"HIDStats",code:64,userInfo:[NSLocalizedDescriptionKey:L10n.t("app.hidStats.duration.error")])
                }
                return .once(seconds)
            }
            return arguments.contains("--hid-stats") ? .continuous:.off
        }
    }
    /// The app's session diagnostics (SessionAvailability on a Mac): stopped with the shared counters, summed in each report.
    package struct Diagnostics {
        package var stop:()->Void = {}
        package var summary:()->String = {""}
        package init() {}
    }
    package static var diagnostics=Diagnostics()
    package static let shared=HIDStats(options:(try? Options.parse(Configuration.launchArguments)) ?? .off)
    package static var enabled:Bool {shared.collecting}
    private struct Durations {
        var count=0,total=0.0,maximum=0.0
        // Fixed buckets: <=1, <=5, <=16, <=50, >50 ms.
        var buckets=[Int](repeating:0,count:5)
        mutating func add(_ seconds:Double) {
            guard seconds.isFinite,seconds>=0 else {return}
            let ms=seconds*1000
            count += 1;total += ms;maximum=max(maximum,ms)
            let index=ms<=1 ? 0:ms<=5 ? 1:ms<=16 ? 2:ms<=50 ? 3:4
            buckets[index] += 1
        }
        var summary:String {
            String(format:L10n.t("app.hidStats.summary.status"),count,count>0 ? total/Double(count):0,maximum)+L10n.t("app.hidStats.buckets.status", ["buckets": buckets])
        }
    }
    private let options:Options,tasks:ConnectionTasks,emit:(String)->Void
    private var started=false,finished=false,expected=0.0,failures=0
    private var writes=Durations(),inputs=Durations(),lags=Durations()
    package private(set) var collecting:Bool
    package init(options:Options,scheduler:ConnectionScheduler = .live,emit:@escaping (String)->Void = {print($0)}) {
        self.options=options;self.tasks=ConnectionTasks(scheduler);self.emit=emit;collecting=options != .off
    }
    package func record(write seconds:Double,ok:Bool) {
        guard collecting else {return}
        writes.add(seconds);if !ok {failures += 1}
    }
    package func record(input seconds:Double) {if collecting {inputs.add(seconds)}}
    package func start() {
        guard collecting,!started,!finished else {return};started=true
        expected=tasks.scheduler.now()+0.01
        tasks.add(0.01,repeating:0.01) { [weak self] in
            guard let self,self.collecting else {return}
            let now=self.tasks.scheduler.now()
            self.lags.add(max(0,now-self.expected));self.expected=now+0.01
        }
        switch options {
        case .off:break
        case .continuous:tasks.add(5,repeating:5) { [weak self] in self?.report() }
        case .once(let seconds):tasks.add(seconds) { [weak self] in
            guard let self,self.collecting else {return};self.report();self.stop()
        }
        }
    }
    package func stop() {
        tasks.cancel();collecting=false;finished=true
        if self === Self.shared {Self.diagnostics.stop()}
    }
    private func report() {
        guard collecting else {return}
        emit(L10n.t("app.hidStats.report.status", ["summary": inputs.summary, "count": writes.count, "failures": failures, "summary2": writes.summary, "summary3": lags.summary, "diagnosticSummary": Self.diagnostics.summary()]))
        writes=Durations();inputs=Durations();lags=Durations();failures=0
    }
}
