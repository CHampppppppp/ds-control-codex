// RecordingStops.swift — REC-LEVEL (issues B2 + F1): a recording or a recognition that ends on its own says so.
//
// Every stop the user did not ask for — the microphone went away, no permission, an error, the length limit, the
// controller dropped mid-dictation — comes here once: one voice-coil cue (`recording-lost`, a preset, so it plays on
// USB and over Bluetooth alike; with the controller itself gone nothing can play, and the line is all there is) and
// one short line. The page reads the last one from the status snapshot (`recordingStop`) and shows the line in the
// notice corner; the memo panel shows it under its clock.
//
// Also here: `SoundPeaks`, the 10 ms peak cells the shared `SoundStrip` block draws (live while recording, and a note's
// waveform for its player).

import DSConfig
import DSRuntime
import Foundation
import PAL

/// Why it ended.
package enum RecordingStop: String, CaseIterable { case deviceLost, permission, error, timeout, controllerLost }
/// What was running.
package enum RecordingKind: String, CaseIterable { case memo, workshop, dictation, transcribe }

package final class RecordingStops {
    package static let shared = RecordingStops()
    package init() {}
    package static let event = "recording-lost"
    package private(set) var last: (id: Int, kind: RecordingKind, reason: RecordingStop, at: Date)?
    package var emit: (String) -> Void = { HapticEvents.shared.emit($0) }
    package var log: (String) -> Void = { print($0) }
    /// Listeners (the memo panel's line).
    private var listeners: [(RecordingKind, RecordingStop) -> Void] = []
    package func listen(_ listener: @escaping (RecordingKind, RecordingStop) -> Void) { listeners.append(listener) }

    package func report(_ kind: RecordingKind, _ reason: RecordingStop) {
        last = ((last?.id ?? 0) + 1, kind, reason, AppEngine.clock.wallNow)
        emit(Self.event)
        log("🎙 " + Self.line(kind, reason))
        listeners.forEach { $0(kind, reason) }
    }

    /// For the status snapshot; `id` grows, so the page shows each stop once.
    package var status: Any {
        last.map { ["id": $0.id, "kind": $0.kind.rawValue, "reason": $0.reason.rawValue, "at": $0.at.timeIntervalSince1970 * 1000] as [String: Any] } ?? NSNull()
    }

    /// The one short line: what stopped, and why.
    package static func line(_ kind: RecordingKind, _ reason: RecordingStop) -> String {
        let what: String
        switch kind {
        case .memo, .workshop: what = L10n.t("app.recordingStop.recording.name")
        case .dictation: what = L10n.t("app.recordingStop.dictation.name")
        case .transcribe: what = L10n.t("app.recordingStop.transcribe.name")
        }
        let why: String
        switch reason {
        case .deviceLost: why = L10n.t("app.recordingStop.deviceLost.hint")
        case .permission: why = L10n.t("app.recordingStop.permission.hint")
        case .error: why = L10n.t("app.recordingStop.error.hint")
        case .timeout: why = L10n.t("app.recordingStop.timeout.hint")
        case .controllerLost: why = L10n.t("app.recordingStop.controllerLost.hint")
        }
        return L10n.t("app.recordingStop.line.error", ["what": what, "why": why])
    }

    /// A start that failed: no permission when the system says so, an error otherwise.
    /// Whether the system lets the app use the microphone; the app gives it.
    package static var microphoneAllowed: () -> Bool = { true }
    package static func reason(starting error: Error) -> RecordingStop { microphoneAllowed() ? .error : .permission }
}

/// Peak per 10 ms cell, 0–127 (the same cells as `WorkshopAudio.summary`).
package enum SoundPeaks {
    /// Seconds one value of a recording's shape covers (`shapeCell` in the page): fine enough for the player's running
    /// bars, which are as wide in time as they were while it recorded (about a tenth of a second).
    package static let shapeCell = 0.05
    /// A value for every `size` samples, 0–1: a note's waveform for its player. Each is the RMS of its 10 ms peaks (the
    /// samples come at `rate`): its highest peak alone is near full scale in every second of speech, a solid block (issue 32).
    package static func buckets(_ samples: [Float], every size: Int, rate: Int = 4_000) -> [Double] {
        guard !samples.isEmpty, size > 0 else { return [] }
        let cell = max(1, rate / 100)
        return stride(from: 0, to: samples.count, by: size).map { start in
            let end = min(samples.count, start + size)
            var sum: Double = 0, cells = 0
            for from in stride(from: start, to: end, by: cell) {
                var top: Float = 0
                for i in from..<min(end, from + cell) { top = max(top, abs(samples[i])) }
                sum += Double(min(1, top)) * Double(min(1, top)); cells += 1
            }
            return ((sum / Double(cells)).squareRoot() * 100).rounded() / 100
        }
    }
    /// A note's recording as one value every `shapeCell` seconds; empty when it cannot be read.
    package static func file(_ url: URL) -> [Double] {
        // 4 kHz is plenty for a shape, and decodes a long note quickly.
        guard let samples = AudioDecoding.mono(url, rate: 4_000) else { return [] }
        return buckets(samples, every: Int(4_000 * shapeCell), rate: 4_000)
    }
    /// 16-bit PCM bytes as 10 ms peak cells at `rate`; `carry` holds a cell split across buffers.
    package static func cells(_ bytes: UnsafeRawBufferPointer, rate: Int, carry: inout (count: Int, top: Int16)) -> [Int] {
        let per = max(1, rate / 100)
        var out: [Int] = []
        let samples = bytes.bindMemory(to: Int16.self)
        for sample in samples {
            carry.top = max(carry.top, sample == .min ? .max : abs(sample)); carry.count += 1
            if carry.count == per { out.append(Int(carry.top) * 127 / Int(Int16.max)); carry = (0, 0) }
        }
        return out
    }
}
