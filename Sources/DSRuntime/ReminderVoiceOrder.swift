import Foundation
import DSConfig

/// Alarm page (maintainer 2026-11-24): which of an alarm's voices plays next, 「乱序或者轮播」, so each time can sound
/// different. Where each alarm stands is remembered across launches (a daily alarm would otherwise always open with its
/// first voice after a restart). Positions are kept by path, so adding, removing, reordering or switching voices off
/// never breaks a round.
package final class ReminderVoiceOrder {
    package struct State: Codable, Equatable {
        /// The voice played last.
        package var last: String?
        /// Shuffle: what is left of this round.
        package var bag: [String] = []
    }
    package static let key = "reminderVoiceOrder"
    package private(set) var states: [String: State] = [:]
    /// nil: kept in memory only (tests).
    private let defaults: UserDefaults?
    /// A random permutation; tests make it fixed.
    package var shuffled: ([String]) -> [String] = { $0.shuffled() }

    package init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        if let data = defaults?.data(forKey: Self.key), let saved = try? JSONDecoder().decode([String: State].self, from: data) { states = saved }
    }

    /// The voice to play now for `item`, moving its turn on; "" when no voice is switched on (the cue only).
    package func next(_ item: ReminderItem) -> String {
        let enabled = item.voices.filter(\.enabled).map(\.path)
        guard !enabled.isEmpty else { return "" }
        var state = states[item.id] ?? State()
        let pick: String
        switch item.order {
        case .rotate:
            // The first switched-on voice after the last one played, in list order (the last may since be off or gone).
            let all = item.voices.map(\.path)
            let start = state.last.flatMap { all.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
            pick = (all[start...] + all[..<start]).first(where: enabled.contains)!
            state.bag = []
        case .shuffle:
            state.bag = state.bag.filter(enabled.contains)
            if state.bag.isEmpty {
                state.bag = shuffled(enabled)
                if state.bag.count > 1, state.bag[0] == state.last { state.bag.swapAt(0, 1) }
            }
            pick = state.bag.removeFirst()
        }
        state.last = pick
        states[item.id] = state
        save()
        return pick
    }

    /// Alarms no longer in the list are forgotten.
    package func keep(only ids: Set<String>) {
        guard states.keys.contains(where: { !ids.contains($0) }) else { return }
        states = states.filter { ids.contains($0.key) }
        save()
    }

    private func save() {
        guard let defaults, let data = try? JSONEncoder().encode(states) else { return }
        defaults.set(data, forKey: Self.key)
    }
}
