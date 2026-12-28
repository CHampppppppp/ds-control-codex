import Foundation

/// Which Agent tier and stillness guard are in force, from the configured rules and the baseline confirmed on the
/// controller. It only reads the configuration's own rules (`effective(confirmed:…)`, `effectiveStillnessGuard`).
package enum PickEffectiveTier {
    package enum Stillness: Equatable {
        case on
        /// Turned off in the configuration, waiting for the confirmations on the controller.
        case pending
        /// Off: the Agent may act on `direct` rules while nobody holds the controller.
        case off
    }

    /// The tier in force everywhere without a rule; nil when the confirmed baseline is unknown (the App is not running).
    package static func global(_ s: CLIAgentStatusSnapshot) -> AgentTier? {
        s.confirmedKnown ? AgentTier.strictest(s.configured.tier, s.confirmed.tier) : nil
    }

    /// The tier in force for one app or domain rule; nil when the confirmed baseline is unknown.
    package static func rule(_ s: CLIAgentStatusSnapshot, bundle: String? = nil, domain: String? = nil) -> AgentTier? {
        s.confirmedKnown ? s.configured.effective(confirmed: s.confirmed, bundle: bundle, domain: domain).effective : nil
    }

    /// Whether the stillness guard is in force. Without a known baseline, only the configuration counts.
    package static func stillnessGuard(_ s: CLIAgentStatusSnapshot) -> Bool {
        s.configured.effectiveStillnessGuard(confirmed: s.confirmedKnown ? s.confirmed : s.configured)
    }

    package static func stillness(_ s: CLIAgentStatusSnapshot) -> Stillness {
        if s.confirmedKnown && !stillnessGuard(s) { return .off }
        if !s.configured.stillnessGuard && s.configured.hasDirectRule { return .pending }
        return .on
    }
}
