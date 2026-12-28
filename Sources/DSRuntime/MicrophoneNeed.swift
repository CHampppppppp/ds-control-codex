// MicrophoneNeed.swift — MIC-GATE: the controller's Bluetooth microphone opens only while DS Control itself records.
//
// The HAL plug-in's "DualSense Microphone" is the system input while dictation is in use (`MicrophoneLock`), so any
// program that watches the default input opens it: System Settings' Sound pane held it for a whole day (2026-12-07/08).
// An open microphone sends 100 frames a second on a link of 133 slots: the control reports drop to 33 a second, and
// every cue is felt on a link that is full.
//
// So a lease from the plug-in no longer opens the microphone by itself. It opens while the lease lasts AND one of the
// reasons below holds (maintainer 2026-12-08: only while we press to dictate or record a note). A program that reads
// the device at any other time gets silence. The other Mac's lease is not gated here: that Mac gates its own.

import Foundation

package final class MicrophoneNeed {
    package enum Reason: Hashable {
        /// The voice button, or a button bound to hold-to-talk, is held.
        case hold
        /// The toggle dictation is on (ended by the next press).
        case toggle
        /// The note panel's own dictation.
        case panel
        /// The interface's dictation (pad mode).
        case pad
        /// A note is recording.
        case memo
        /// The workshop records a sound.
        case workshop
    }
    package static let shared = MicrophoneNeed()
    package init() {}
    private var reasons: Set<Reason> = []   // main thread
    /// Main thread: whether any reason holds now.
    package var onChange: (Bool) -> Void = { _ in }
    package var needed: Bool { !reasons.isEmpty }

    /// Main thread: no reason holds and nobody listens (a new `ConnectionRuntime` starts from here).
    package func reset() { reasons = []; onChange = { _ in } }

    /// Any thread; the change is applied on the main thread, in order.
    package func set(_ reason: Reason, _ on: Bool) {
        onMainThread { [self] in
            let before = needed
            if on { reasons.insert(reason) } else { reasons.remove(reason) }
            if needed != before { onChange(needed) }
        }
    }
}
