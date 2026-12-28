// GO-5: the controller over a whole `dsctl go` run. The run begins with `go-start`
// and the tier's light, ends with `go-done` or `go-break`, and fills the player lights as it goes. Each line that
// changes something gets its place on the speed curve and its own feel (state/PickGoFeel.swift); a wait beats like a
// heart and dings when its element shows; `?` is a shutter; a passed-over `~` line a soft empty beat.
//
// Nothing here looks at whether a step came from a loop, a rule or a line on its own: the feel is the kind of action's.
import DSConfig
import Foundation
import DSBase
import DSProtocol
import DSRuntime
import PAL

extension PickScriptRun {
    /// A run of more than one line, or with structures: it gets go-start, go-done / go-break and the progress light.
    /// A single line is felt as that line alone.
    package var isSeries: Bool { request.go?.structured == true || mainSteps > 1 }

    /// The reaction time of a line that changes something: `go` follows the speed curve, `pick run` the step delay.
    package var stepLead: Double? { isGo ? goLead : stepDelay }

    /// Breaks the person caused or cannot feel: their own cue (○ deny, takeover) already says it; a locked screen has
    /// nobody there.
    package static let quietBreaks: Set<String> = ["STOPPED_BY_PERSON", "TAKEOVER", AgentPickService.screenLockedCode]

    /// The heartbeat of a waiting line, one every this many seconds.
    package static let waitBeatEvery = 0.8

    /// The program's lines that change something (a plain program: each runs once).
    package var actionCount: Int {
        request.steps.prefix(mainSteps).filter { !$0.kind.readOnly }.count
    }

    package func beginFeel() {
        service.goFeel = PickGoFeel()
        guard isSeries else { return }
        _ = service.cue(.goStart, 0)
        service.goLight(.start(service.permissions.resolve(bundle: baseSnapshot.bundle, domain: baseSnapshot.domain).effective))
    }

    package func endFeel(_ failure: CLIPickRunFailure?) {
        let pan = service.goFeel?.lastPan ?? 0
        service.goFeel = nil
        guard isSeries else { return }
        guard let failure else {
            _ = service.cue(.goDone, 0)
            service.goLight(.done)
            return
        }
        if !Self.quietBreaks.contains(failure.code) { _ = service.cue(.goBreak, pan) }
        service.goLight(.broke)
    }

    /// Before a step runs: the progress light; for a line that changes something, its reaction time and its feel.
    package func paceAndFeel(_ step: CLIPickRunStep, at idx: Int) {
        if isSeries, idx < mainSteps { service.goLight(.progress(Double(idx) / Double(max(1, mainSteps)))) }
        guard !step.kind.readOnly else { return }
        let count = request.go?.structured == true ? nil : actionCount
        goLead = GoPace.interval(index: paced, remaining: remainingActions(after: idx), count: count)
        paced += 1
        service.goFeel?.interval = goLead
        service.goFeel?.verb = GoVerbFeel.beats(for: step.kind)
    }

    /// The lines that change something after this one, when that is known: nil inside a rule, or while a structure
    /// (a loop's end, a branch, an `else`) is still ahead, since how often the rest runs is not known yet.
    package func remainingActions(after idx: Int) -> Int? {
        guard machine.inRule == nil else { return nil }
        var count = 0
        for step in request.steps.prefix(mainSteps).dropFirst(idx + 1) {
            if step.kind.isControl { return nil }
            if !step.kind.readOnly { count += 1 }
        }
        return count
    }

    /// A `w` line polls: the first poll and then one every `waitBeatEvery` seconds beats; the progress light breathes.
    package func waitBeat(elapsed: Double, interval: Double) {
        guard isGo else { return }
        if elapsed <= 0 { service.goLight(.waiting(true)) }
        let beat = elapsed <= 0 || Int(elapsed / Self.waitBeatEvery) > Int(max(0, elapsed - interval) / Self.waitBeatEvery)
        if beat { _ = service.cue(.goBeat, service.goFeel?.lastPan ?? 0) }
    }

    /// The wait is over: found (a ding) or not.
    package func waitOver(found: Bool) {
        guard isGo else { return }
        service.goLight(.waiting(false))
        if found { _ = service.cue(.goDing, service.goFeel?.lastPan ?? 0) }
    }
}
