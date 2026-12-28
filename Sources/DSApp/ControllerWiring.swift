// ControllerWiring.swift — the parts of the program that stand alone (the coils, the light, the confirmation, the usage log …)
// get their controller here. Called first; without it they do nothing.
import DSAudio
import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL
import PickCore
import VoiceCoil

extension ControllerParts {
    package func wire() {
        let hid = hid, output = output, desk = desk, foreground = foreground, peer = peer
        let away = { Handoff.shared.forwarding }

        var system = Handoff.System()
        system.peerLink = peer.link; system.name = peer.name; system.bounds = peer.bounds; system.warp = peer.warp
        system.releaseMouseButtons = peer.releaseMouseButtons; system.addresses = peer.addresses
        system.connection = hid
        system.owner = .init(available: { hid().ready && hid().transport.map { $0 != .remote } == true }, transport: { hid().transport },
                             product: { UInt16(truncatingIfNeeded: hid().product ?? 0x0CE6) }, write: { hid().send($0) },
                             coils: { VoiceCoilHaptics.shared.playOnController(left: $0, right: $1) }, stopCoils: { VoiceCoilHaptics.shared.stopOnController() },
                             speaker: { (ReminderSpeaker.current?.playHere($0) ?? 0) > 0 }, stopSpeaker: { ReminderSpeaker.current?.stopHere() })
        Handoff.system = system

        var usage = UsageRuntime.System()
        usage.frontApp = { foreground.current?.id ?? "" }
        usage.watchFrontApp = { changed in
            let watching = foreground.onChange { changed($0?.id) }
            return { watching.cancel() }
        }
        UsageRuntime.system = usage
        UsageRuntime.control = desk
        HIDConnection.writeTimed = { seconds, ok in if HIDStats.enabled { HIDStats.shared.record(write: seconds, ok: ok) } }

        let coils = VoiceCoilHaptics.shared, events = HapticEvents.shared
        coils.connection = hid; coils.forwarding = away
        coils.use(self.coils)
        events.forwarding = away
        events.playPreset = { (try? output.haptics.play(named: $0, priority: $1)) ?? false }

        var light = LightFeedback.Environment()
        light.battery = { Reminders.shared.battery }
        light.forwarding = { hid().transport == .remote }
        light.app = { foreground.current?.id }
        light.reminderLight = {
            guard let playing = ReminderService.shared.playing else { return nil }
            return Reminders.shared.items.first { $0.id == playing.reminder.id }?.light
        }
        light.stillnessLight = { AgentStillnessGuard.shared.lightFrame(at: $0, settings: $1) }
        light.goRunLight = { PickGoLight.shared.frame(at: $0, settings: $1) }
        LightFeedback.environment = light
        LightFeedback.indicators = { output.stageIndicators(player: $0, mic: $1) }

        Lab.shared.setTrigger = { output.haptics.labTrigger($0) }
        Lab.shared.transport = { hid().transport?.rawValue }
        Reminders.shared.away = away
        PhysicalConfirm.shared.environment = .live(connection: hid, forwarding: away)
        AgentStillnessGuard.shared.environment = .live(connection: hid)
        StoreToolHost.controller = .init(free: { output.ready && !away() }, desktop: { desk().enabled }, haptics: { output.haptics })
        RecordingStops.microphoneAllowed = microphoneAllowed
        TriggerCalibration.stored = { LocalStore.shared.value(TriggerCalibration.section, $0) }
        TriggerCalibration.store = { LocalStore.shared.set(TriggerCalibration.section, $0, $1) }
    }
}

extension PadOutput {
    /// The one controller's output. A controller that is lost takes the stillness it was judged by with it.
    package static func app(connection: @escaping () -> HIDConnection) -> PadOutput {
        PadOutput(connection: connection, forwarding: { Handoff.shared.forwarding }, onClear: { AgentStillnessGuard.shared.reset() })
    }
}

/// What a controller does, into the usage log.
package struct UsageRecorder: UsageRecording {
    package init() {}
    package func attach(_ controller: PadDevice) { UsageRuntime.attach(controller) }
    package func frame(_ controller: PadDevice) { UsageRuntime.frame(controller) }
    package func physical(_ controller: PadDevice, outputs: [DesktopInput.Output], initial: Bool) {
        UsageRuntime.physical(controller, outputs: outputs, initial: initial)
    }
    package func cancel(_ controller: PadDevice, reason: String, remove: Bool) { UsageRuntime.cancel(controller, reason: reason, remove: remove) }
}
