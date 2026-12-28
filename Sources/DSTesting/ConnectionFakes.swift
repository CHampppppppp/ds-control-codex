import DSBase
import DSProtocol
import DSRuntime
import Foundation
import PAL

final class ConnectionClock {
    final class Job {
        var deadline: Double; let interval: Double?; let action: () -> Void
        var cancelled = false
        init(_ deadline: Double, _ interval: Double?, _ action: @escaping () -> Void) {
            self.deadline=deadline; self.interval=interval; self.action=action
        }
    }
    var now = 0.0
    var jobs: [Job] = []
    var scheduler: ConnectionScheduler {
        .init(now: { self.now }, schedule: { delay, interval, action in
            let job=Job(self.now+delay,interval,action); self.jobs.append(job)
            return { job.cancelled=true }
        })
    }
    var active: Int { jobs.filter { !$0.cancelled }.count }
    func advance(_ seconds: Double) {
        let end=now+seconds
        var iterations=0
        while let job=jobs.filter({ !$0.cancelled && $0.deadline<=end }).min(by: { $0.deadline<$1.deadline }) {
            iterations += 1
            precondition(iterations<10000,"unbounded scheduled work")
            now=job.deadline
            if let interval=job.interval { job.deadline += interval } else { job.cancelled=true }
            job.action()
        }
        now=end
    }
}

final class FakeHIDSystem {
    var initial: [HIDEndpoint] = []
    private var present: [UInt64:HIDEndpoint] = [:]
    /// Devices whose removal notification the system never delivers.
    var missedRemovals: Set<UInt64> = []
    var match: ((HIDEndpoint) -> Void)?
    var remove: ((UInt64) -> Void)?
    var starts=0, stops=0, openResult: HIDResult=HIDCode.success
    /// Called whenever the runtime (re)starts HID discovery; `running` is whether discovery is live.
    var onStart: (() -> Void)?
    var running: Int { match == nil ? 0 : 1 }
    var reports: [(UInt64,[UInt8])] = []
    var failure: HIDResult=HIDCode.success
    /// Every subscription ever made (tests replay stale ones); `live` holds the current ones.
    var inputHandlers: [UInt64: [(HIDInputReport) -> Void]] = [:]
    private var live: [UUID: (UInt64,(HIDInputReport) -> Void)] = [:]
    var activeInputs: Int { live.count }
    func deliver(_ id: UInt64?, _ report: HIDInputReport) { for (owner,receive) in Array(live.values) where id == nil || owner == id { receive(report) } }
    var onWrite: () -> Void = {}
    var seized: [Bool] = [], seizeResult: HIDResult=HIDCode.success
    var system: HIDSystem {
        .init(start: { match, remove in
            self.starts += 1; defer { self.onStart?() }; self.present=Dictionary(uniqueKeysWithValues:self.initial.map {($0.id,$0)})
            // The system's own device list follows hot-plug notifications, as the system does.
            self.match={ self.present[$0.id]=$0; match($0) }
            self.remove={ if !self.missedRemovals.contains($0) {self.present[$0]=nil; remove($0)} else {self.present[$0]=nil} }
            return self.openResult
        }, scan: { Array(self.present.values) }, stop: { self.stops += 1; self.match=nil; self.remove=nil })
    }
    func endpoint(_ id: UInt64, transport: String="USB", product: Int=0x0CE6, usage: Int=5) -> HIDEndpoint {
        let endpoint=HIDEndpoint(id:id,vendor:0x054C,product:product,transport:transport,usagePage:1,usage:usage) { [weak self] report in
            guard let self else { return HIDResult(bitPattern:0xE00002C0) /* kIOReturnNoDevice */ }
            self.reports.append((id,report)); self.onWrite(); return self.failure
        }
        endpoint.exclusive = { [unowned self] in self.seized.append($0); return self.seizeResult }
        endpoint.subscribeInput = { [unowned self] receive in
            let token=UUID(); self.live[token]=(id,receive)
            self.inputHandlers[id,default:[]].append(receive)
            return { [weak self] in self?.live[token]=nil }
        }
        return endpoint
    }
}
