import PickCore

/// Runs work at once; delayed work waits in `pending` until `advance`.
final class StepExecutor: PickExecutor {
    var time = 0.0
    var pending: [(at: Double, work: () -> Void)] = []
    func async(_ work: @escaping () -> Void) { work() }
    func after(_ seconds: Double, _ work: @escaping () -> Void) { pending.append((time + seconds, work)) }
    /// Moves time on, running what falls due (in order, including work scheduled meanwhile).
    func advance(_ seconds: Double) {
        let end = time + seconds
        while let next = pending.enumerated().filter({ $0.element.at <= end + 1e-9 }).min(by: { $0.element.at < $1.element.at }) {
            pending.remove(at: next.offset)
            time = next.element.at
            next.element.work()
        }
        time = end
    }
}
