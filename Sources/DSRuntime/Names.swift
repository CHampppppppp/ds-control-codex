import DSBase
import DSConfig
import DSProtocol
import Foundation
import PAL
import VoiceCoil

/// CFG-CORE: everything the app refers to by name — voice-coil cues, the events that play them, light states and their
/// priority, trigger uses. Each domain hands in its own part (`Names.haptics` in `HapticCues.swift`, `Names.web` in
/// `WebHaptics.swift`, …); a new name is one line in that domain's file. The list of parts is the only thing here.
package struct Names {
    /// A sound for the voice coils: a motor preset from `HapticPresets` (played through `HapticPlayback`, with its
    /// priorities and timing), or grains rendered on the spot (stereo, so a pan is felt).
    package struct Cue {
        package enum Kind {
            case preset
            case grains((CueContext) -> (L: [Float], R: [Float]))
        }
        package let name: String
        package let kind: Kind
        package static func preset(_ name: String) -> Self { .init(name: name, kind: .preset) }
        package static func grains(_ name: String, _ render: @escaping (CueContext) -> (L: [Float], R: [Float])) -> Self {
            .init(name: name, kind: .grains(render))
        }
        package init(name: String, kind: Kind) {
            self.name = name; self.kind = kind
        }
    }
    /// What a grains cue is rendered with: the chosen feel and strength, and where the sound sits (-1 left … +1 right).
    package struct CueContext {
        package var feel: String, strength: Double, pan: Double
        package init(feel: String, strength: Double, pan: Double) {
            self.feel = feel; self.strength = strength; self.pan = pan
        }
    }
    /// Something that happened, and the cue it plays.
    package struct Event {
        package let name: String
        package let cue: String
        package var priority: HapticPlayback.Priority = .layer
        package init(name: String, cue: String, priority: HapticPlayback.Priority = .layer) {
            self.name = name; self.cue = cue; self.priority = priority
        }
    }

    package var cues: [Cue] = []
    package var events: [Event] = []
    package var lightStates: [LightBarState] = []
    /// Highest first. A light state not listed here is never shown.
    package var lightPriority: [String] = []
    package var triggerUses: [TriggerUse] = []

    /// The parts, one per domain (D1). Adding a name never edits this list.
    package static let contributions: [Names] = [.haptics, .web, .wheel, .reminders, .input, .light, .triggers, .workshop, .lab, .setup, .physicalConfirm, .tool, .configSafety, .memoTidy, .agentPick, .padKeyboard]
    package static let table = Table(contributions)

    /// All parts merged, looked up by name.
    package struct Table {
        package let cues: [String: Cue]
        package let events: [String: Event]
        package let lightStates: [String: LightBarState]
        package let lightPriority: [String]
        package let triggerUses: [TriggerUse]
        /// Names given twice (in the same kind); a test keeps this empty.
        package let duplicates: [String]
        package init(_ parts: [Names]) {
            var duplicates: [String] = []
            func merge<T>(_ items: [T], _ name: (T) -> String, _ kind: String) -> [String: T] {
                var result: [String: T] = [:]
                for item in items where result.updateValue(item, forKey: name(item)) != nil { duplicates.append(kind + ":" + name(item)) }
                return result
            }
            cues = merge(parts.flatMap(\.cues), \.name, "cue")
            events = merge(parts.flatMap(\.events), \.name, "event")
            lightStates = merge(parts.flatMap(\.lightStates), \.name, "light")
            let uses = parts.flatMap(\.triggerUses)
            _ = merge(uses, \.name, "trigger")
            triggerUses = uses
            lightPriority = parts.flatMap(\.lightPriority)
            for (event, entry) in events where cues[entry.cue] == nil { duplicates.append("missing-cue:" + event) }
            self.duplicates = duplicates
        }
        /// Cue names, for checking a name a configuration refers to.
        package var cueNames: Set<String> { Set(cues.keys) }
    }
    package init(cues: [Cue] = [], events: [Event] = [], lightStates: [LightBarState] = [], lightPriority: [String] = [], triggerUses: [TriggerUse] = []) {
        self.cues = cues; self.events = events; self.lightStates = lightStates; self.lightPriority = lightPriority; self.triggerUses = triggerUses
    }
}
