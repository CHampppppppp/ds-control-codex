// PICK-GUARD: every number the physical confirmation decides with, in one place, for tuning on the controller.
// First-pass values (design §3.3 「提议，真机调参」); the work document lists them with the reason for each.

import Foundation

extension PhysicalConfirm {
    package struct Tuning: Equatable {
        // ---- The gesture ----
        /// Each stick's target is one of this many directions, evenly spaced from straight up.
        package var directions = 8
        /// Pushed at least this far (0…1) and within this many degrees of the target.
        package var magnitude = 0.80, tolerance = 20.0
        /// Once in range, it counts as left only below / beyond these (a little give, so a hand at the edge does
        /// not restart the hold on every report).
        package var leaveMagnitude = 0.75, leaveTolerance = 24.0
        /// Both triggers held inside this band (0…1); its top stays below the skill wheel's 0.92.
        package var band = 0.30...0.70
        /// A trigger counts as out of the band only past these.
        package var leaveBand = 0.27...0.73
        /// Defaults and the limits a request may ask for (seconds).
        package var hold = 2.0, holdRange = 1.0...10.0
        package var timeout = 15.0, timeoutRange = 5.0...60.0
        /// A restart cue only after the hold had lasted this long (an edge flicker stays quiet).
        package var restartCueAfter = 0.15

        // ---- After the answer ----
        /// The sticks and triggers still held when the request ends stay the confirmation's until each is let go: back
        /// within this of centre (a stick, 0…1) or under this (a trigger). The hand that held the gesture must not
        /// drift the page or flip it with the triggers (maintainer on the controller 2026-11-30). A stick is let go
        /// inside the page's scroll dead zone; a trigger well under the page's rest (`WebLayer.triggerRest`, 0.2), so
        /// letting it go never reads as a pull.
        package var releaseStick = Double(WebLayer.scrollDead), releaseTrigger = 0.1
        /// Seconds after which they are handed back anyway (a stick that never comes back under `releaseStick`).
        package var releaseLimit = 10.0
        /// The most reports one request keeps for the record of a refused hold (`PhysicalConfirmEvidence.swift`):
        /// 16 s at 250 Hz.
        package var keptReports = 4000

        // ---- Check 2: continuity (sensor clock, 3 MHz) ----
        /// The fewest distinct reports a hold must carry. Was 50; at the 10 Hz floor a 2 s hold carries 20 (B10, 2026-12-07).
        package var minimumReports = 15
        /// No step between two reports longer than this (seconds of sensor time). Over Bluetooth a few reports go missing
        /// now and then (the radio, the cues' sound on the same link); up to here that is a hiccup. A longer gap in the
        /// hold starts the hold over (what the hand did meanwhile was not seen), so the check itself never meets one
        /// from the controller. Was 0.05, which could refuse a real hand on Bluetooth (2026-11-30).
        package var maximumGap = 0.25
        /// The median report rate must be a controller's (Hz): Bluetooth 66 (the 15 ms link a Mac sometimes keeps,
        /// `LinkRhythmWatch`), 133 (7.5 ms) or 250; USB up to 1000. Was 100…, which refused every hold on a 15 ms link.
        /// Was 40… until B10 (2026-12-07): a link at 30 ms (33 Hz) refused every hold. The maintainer set the floor at 10:
        /// what a script could fake is caught by the other checks, and a hand is a hand at any of these rates.
        package var rate = 10.0...1100.0
        /// Sensor time over host time for the hold, within this ratio of 1.
        package var clockSkew = 0.25

        // ---- Check 3: the hand's jitter in the analog values ----
        /// At least this many distinct values (a stick: distinct points) over the hold. A finger holding a trigger still
        /// reads as one count flickering to the next; that is two. Was 3 (2026-11-30).
        package var minimumDistinct = 2
        /// A stick whose every report is at least this far out (0…1) is pushed against its gate. The gate holds it
        /// still to the last count, so a stick there may read as one point (maintainer on the controller 2026-11-26:
        /// 「卡位之后…看上去是不动的，但这其实是我人手操作的」). It is not failed for being constant; the triggers, which sit
        /// mid-travel in their band, the motion sensors (check 4) and the sensor clock (check 2) still have to be a
        /// hand's. Moving there, it is still checked for ramps and repeats.
        package var rimMagnitude = 0.90
        /// Equal steps: this share of the changes the same step, and this share of the gaps between them the same; over
        /// at least `rampChanges` changes that spread across at least `rampSpan` of the hold. A hand moving a value a few
        /// counts in one smooth go also changes it by one count a report, for a moment; only a clock does so all along.
        /// Before 2026-11-30 three changes were enough, which refused a still hand's one small slide.
        package var rampShare = 0.90
        package var rampChanges = 8, rampSpan = 0.5
        /// Periodic: the steps' normalised autocorrelation reaches this at some lag 2…n/2, after it had fallen to 0.
        package var periodic = 0.90
        /// The periodic test only looks at a series whose steps change at least this share of the time; a series that
        /// barely moves has too little variance to say anything (if it never moved, "constant" already failed it).
        package var periodicActive = 0.25
        /// The two triggers must enter the band at least this many reports apart; 0 is off. Off since 2026-11-30: over
        /// Bluetooth a report comes every 7.5 or 15 ms, and two fingers squeezing together often land in the same one,
        /// so it refused hands and told nothing about a script.
        package var triggerEntryApart = 0

        // ---- Check 4: held in a hand ----
        /// Standard deviation over the hold, on the axis that moves most: gyro °/s, accelerometer g.
        package var gyroTremor = 0.4, accelTremor = 0.003

        // ---- Check 5: single use ----
        /// A hold whose reports are at least this share the reports of an earlier confirmed hold is a replay.
        package var replayShare = 0.5
        /// How many confirmed holds are remembered for that.
        package var remembered = 8

        package init() {}
        package static let shipped = Tuning()
    }
}
