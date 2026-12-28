import DSConfig
import DSRuntime
import Foundation

extension ConfigNames {
    /// The App's table as the library's data. A trigger use's label is found back as its dictionary key.
    static func fromApp() throws -> ConfigNames {
        let table = Names.table
        let source = L10n.table(L10n.sourceLanguage)
        let uses = try table.triggerUses.map { use -> ConfigNames.TriggerUseName in
            let matching = source.filter { $0.value == use.label }.keys.sorted()
            // The same text may be another label too (`L1 组合层`): the trigger use's own key wins.
            let own = matching.filter { $0.hasPrefix("app.hapticTrigger.use.") }
            let keys = own.isEmpty ? matching : own
            guard keys.count == 1 else { throw NSError(domain: "label of \(use.name) matches \(keys)", code: 1) }
            return .init(name: use.name, labelKey: keys[0], effect: use.effect)
        }
        return ConfigNames(cues: Array(table.cues.keys), coilCues: HapticCueRouting.builtInCoilCues, events: table.events.mapValues(\.cue),
                           lightStates: table.lightStates.mapValues { .init(look: $0.look, timed: $0.timed) },
                           lightPriority: table.lightPriority, triggerUses: uses, triggerPresets: TriggerUse.builtIn)
    }
}
