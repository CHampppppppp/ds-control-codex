import Foundation

/// PICK-AGENT (requirements 7–15, design §3): the three interaction tiers for Agents (`direct`, `confirm`, `guide`),
/// global and per-app / per-domain overrides, and pure value-level resolution + confirmation-gate comparison.
package enum AgentTier: String, CaseIterable, Comparable {
    case direct
    case confirm
    case guide

    /// Strictness rank: `direct` (0, loosest) < `confirm` (1) < `guide` (2, strictest).
    package var strictness: Int {
        switch self {
        case .direct: 0
        case .confirm: 1
        case .guide: 2
        }
    }

    package static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.strictness < rhs.strictness
    }

    /// Returns the stricter of two tiers (`guide` > `confirm` > `direct`).
    package static func strictest(_ a: Self, _ b: Self) -> Self {
        Swift.max(a, b)
    }

    package var label: String {
        L10n.of("app.config.agent.tier", rawValue + ".name")
    }
}

extension Configuration {
    package struct Agent: ConfigurationBlock {
        package static let key = "agent"
        package static let maxRules = 64

        package var tier: AgentTier = .confirm
        package var apps: [String: AgentTier] = [:]
        package var domains: [String: AgentTier] = [:]
        package var speech: Bool = false
        package var stillnessGuard: Bool = true

        package init() {}

        package init(tier: AgentTier = .confirm, apps: [String: AgentTier] = [:], domains: [String: AgentTier] = [:], speech: Bool = false, stillnessGuard: Bool = true) {
            self.tier = tier
            self.apps = apps
            self.domains = domains
            self.speech = speech
            self.stillnessGuard = stillnessGuard
        }

        @PerLanguage package static var fields: [ConfigurationField<Self>] = [
            .init(
                name: "tier",
                label: L10n.t("app.config.agent.tier.label"),
                parse: { block, value, path in block.tier = try parseTier(value, path) },
                write: { $0.tier.rawValue },
                equal: { $0.tier == $1.tier },
                setting: [
                    "kind": "choice",
                    "options": AgentTier.allCases.map { ["value": $0.rawValue, "label": $0.label] },
                ]
            ),
            .init(
                name: "apps",
                label: L10n.t("app.config.agent.apps.label"),
                parse: { block, value, path in block.apps = try parseApps(value, path) },
                write: { $0.apps.mapValues(\.rawValue) },
                equal: { $0.apps == $1.apps },
                setting: ["kind": "agentApps"]
            ),
            .init(
                name: "domains",
                label: L10n.t("app.config.agent.domains.label"),
                parse: { block, value, path in block.domains = try parseDomains(value, path) },
                write: { $0.domains.mapValues(\.rawValue) },
                equal: { $0.domains == $1.domains },
                setting: ["kind": "agentDomains"]
            ),
            .bool("speech", L10n.t("app.config.agent.speech.label"), \.speech),
            .bool("stillnessGuard", L10n.t("app.config.agent.stillnessGuard.label"), \.stillnessGuard),
        ]

        // MARK: Parsing & Canonicalization

        package static func parseTier(_ value: JSON, _ path: String) throws -> AgentTier {
            let raw = try Configuration.choice(value, path, AgentTier.allCases.map(\.rawValue))
            return AgentTier(rawValue: raw)!
        }

        package static func isValidBundleID(_ bundle: String) -> Bool {
            bundle.range(of: "^[A-Za-z0-9][A-Za-z0-9._-]{0,254}$", options: .regularExpression) != nil
        }

        package static func isValidDomain(_ domain: String) -> Bool {
            guard !domain.isEmpty, domain.utf8.count <= 253 else { return false }
            if domain == "localhost" { return true }
            let labels = domain.split(separator: ".", omittingEmptySubsequences: false)
            guard labels.count >= 2 else { return false }
            if labels.count == 4 && labels.allSatisfy({ label in
                guard !label.isEmpty, label.count <= 3, label.allSatisfy(\.isASCII), label.allSatisfy(\.isNumber) else { return false }
                if label.count > 1 && label.first == "0" { return false }
                guard let octet = Int(label), (0...255).contains(octet) else { return false }
                return true
            }) {
                return true
            }
            let labelPattern = "^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$"
            for label in labels {
                guard !label.isEmpty, label.count <= 63,
                      String(label).range(of: labelPattern, options: .regularExpression) != nil else {
                    return false
                }
            }
            guard let tld = labels.last, tld.contains(where: { $0 >= "a" && $0 <= "z" }) else { return false }
            return true
        }

        /// Extracts a normalized lowercase domain (no scheme, port, path, or trailing dot) from user input or a URL.
        package static func canonicalDomain(_ raw: String) -> String? {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            let candidate: String
            if trimmed.contains("://") {
                guard let url = URL(string: trimmed),
                      let scheme = url.scheme?.lowercased(),
                      scheme == "http" || scheme == "https",
                      let host = url.host else {
                    return nil
                }
                candidate = host
            } else {
                let withoutSlash = trimmed.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? trimmed
                if let colon = withoutSlash.lastIndex(of: ":"), !withoutSlash.contains("[") {
                    candidate = String(withoutSlash[..<colon])
                } else {
                    candidate = withoutSlash
                }
            }
            var lowered = candidate.lowercased()
            while lowered.hasSuffix(".") { lowered.removeLast() }
            return isValidDomain(lowered) ? lowered : nil
        }

        /// Extracts normalized host from a browser page URL (`https://gist.github.com/foo` -> `gist.github.com`);
        /// returns nil for non-web schemes (`chrome://`, `about:blank`, `file://`, etc.) or IP literals unless matched.
        package static func host(fromPageURL urlString: String?) -> String? {
            guard let urlString, !urlString.isEmpty, let url = URL(string: urlString),
                  let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
                  let rawHost = url.host?.lowercased(), !rawHost.isEmpty else {
                return nil
            }
            var host = rawHost
            while host.hasSuffix(".") { host.removeLast() }
            return host.isEmpty ? nil : host
        }

        package static func parseApps(_ value: JSON, _ path: String) throws -> [String: AgentTier] {
            guard case .object(let entries) = value, entries.count <= maxRules else {
                throw Invalid(path, L10n.t("app.config.agent.apps.shape.error", ["max": maxRules]))
            }
            var result: [String: AgentTier] = [:]
            for (bundle, entry) in entries {
                let at = path + "." + bundle
                guard AppRef.isValidKey(bundle, legacy: isValidBundleID) else {
                    throw Invalid(at, L10n.t("app.config.agent.apps.bundle.error"))
                }
                result[bundle] = try parseTier(entry, at)
            }
            return result
        }

        package static func parseDomains(_ value: JSON, _ path: String) throws -> [String: AgentTier] {
            guard case .object(let entries) = value, entries.count <= maxRules else {
                throw Invalid(path, L10n.t("app.config.agent.domains.shape.error", ["max": maxRules]))
            }
            var result: [String: AgentTier] = [:]
            for (domain, entry) in entries {
                let at = path + "." + domain
                guard isValidDomain(domain) else {
                    throw Invalid(at, L10n.t("app.config.agent.domains.domain.error"))
                }
                result[domain] = try parseTier(entry, at)
            }
            return result
        }

        // MARK: Tier Resolution (Requirement 9, Design §3.1)

        package enum RuleSource: Equatable {
            case global
            case app(String)
            case domain(String)
        }

        package struct ResolvedTier: Equatable {
            package let tier: AgentTier
            package let source: RuleSource
            package init(tier: AgentTier, source: RuleSource) {
                self.tier = tier
                self.source = source
            }
        }

        /// Resolves the configured tier for `(bundle, domain)`:
        /// 1. Longest matching domain rule (`host == rule` or `host.hasSuffix("." + rule)`) wins over everything (including browser app rule).
        /// 2. Otherwise `apps[bundle]` if present.
        /// 3. Otherwise global `tier`.
        package func resolve(bundle: String?, domain: String?) -> ResolvedTier {
            if let rawDomain = domain?.lowercased(), !rawDomain.isEmpty {
                var host = rawDomain
                while host.hasSuffix(".") { host.removeLast() }
                if let match = domains.keys
                    .filter({ host == $0 || host.hasSuffix("." + $0) })
                    .max(by: { $0.utf8.count < $1.utf8.count }),
                   let domainTier = domains[match] {
                    return ResolvedTier(tier: domainTier, source: .domain(match))
                }
            }
            if let bundle, let appTier = apps[bundle] {
                return ResolvedTier(tier: appTier, source: .app(bundle))
            }
            return ResolvedTier(tier: tier, source: .global)
        }

        // MARK: Confirmation Gate Comparison (Requirements 14–15, Design §3.2)

        package enum LooserScope: Equatable {
            case global
            case app(String)
            case domain(String)
        }

        package struct LooserChange: Equatable {
            package let scope: LooserScope
            package let confirmed: AgentTier
            package let configured: AgentTier
        }

        /// Effective tier under confirmation gate: stricter of `self` (configured) and `confirmed` (last physically confirmed).
        package func effective(confirmed: Self, bundle: String?, domain: String?) -> (effective: AgentTier, effectiveSource: RuleSource, configured: ResolvedTier, confirmed: ResolvedTier, unconfirmed: Bool) {
            let cfg = resolve(bundle: bundle, domain: domain)
            let cfm = confirmed.resolve(bundle: bundle, domain: domain)
            let eff = AgentTier.strictest(cfg.tier, cfm.tier)
            let unconfirmed = cfg.tier < cfm.tier
            let effSource = unconfirmed ? cfm.source : cfg.source
            return (eff, effSource, cfg, cfm, unconfirmed)
        }

        /// Lists every rule where `self` (configured) would allow a looser tier than `confirmed`.
        /// Invariant: non-empty iff there exists some `(bundle, domain)` where `self.resolve < confirmed.resolve`.
        package func looserChanges(than confirmed: Self) -> [LooserChange] {
            var out: [LooserChange] = []
            if tier < confirmed.tier {
                out.append(LooserChange(scope: .global, confirmed: confirmed.tier, configured: tier))
            }
            let allBundles = Set(apps.keys).union(confirmed.apps.keys).sorted()
            for bundle in allBundles {
                let cfg = resolve(bundle: bundle, domain: nil).tier
                let cfm = confirmed.resolve(bundle: bundle, domain: nil).tier
                if cfg < cfm, apps[bundle] != confirmed.apps[bundle] {
                    out.append(LooserChange(scope: .app(bundle), confirmed: cfm, configured: cfg))
                }
            }
            let probeBundles: [String?] = [nil] + allBundles.map(Optional.some)
            let allDomains = Set(domains.keys).union(confirmed.domains.keys).sorted()
            for domain in allDomains {
                var worstPair: (cfm: AgentTier, cfg: AgentTier)?
                for b in probeBundles {
                    let cfg = resolve(bundle: b, domain: domain).tier
                    let cfm = confirmed.resolve(bundle: b, domain: domain).tier
                    if cfg < cfm {
                        // Avoid duplicating a pure global/app loosening when neither config nor confirmed defines a rule on this domain
                        if domains[domain] != confirmed.domains[domain] {
                            if let cur = worstPair {
                                if cfg < cur.cfg || (cfg == cur.cfg && cfm > cur.cfm) { worstPair = (cfm, cfg) }
                            } else {
                                worstPair = (cfm, cfg)
                            }
                        }
                    }
                }
                if let pair = worstPair {
                    out.append(LooserChange(scope: .domain(domain), confirmed: pair.cfm, configured: pair.cfg))
                }
            }
            return out
        }

        package var hasDirectRule: Bool {
            tier == .direct || apps.values.contains(.direct) || domains.values.contains(.direct)
        }

        package func effectiveStillnessGuard(confirmed: Self) -> Bool {
            !hasDirectRule || stillnessGuard || confirmed.stillnessGuard
        }

        package func isStillnessLooser(than confirmed: Self) -> Bool {
            hasDirectRule && !stillnessGuard && confirmed.stillnessGuard
        }

        /// Returns a tightened confirmation baseline so any rule in `self` that is stricter than `confirmed` takes effect
        /// immediately in the baseline as well (switching back later will again require physical confirmation).
        /// Invariant: for every `(bundle, domain)`, `tightened.resolve(bundle, domain).tier == max(self.resolve, confirmed.resolve)`.
        package func tightenedBaseline(from confirmed: Self) -> Self {
            var next = Self(
                tier: AgentTier.strictest(tier, confirmed.tier),
                apps: [:],
                domains: [:],
                speech: speech,
                stillnessGuard: effectiveStillnessGuard(confirmed: confirmed)
            )
            let allBundles = Set(apps.keys).union(confirmed.apps.keys).sorted()
            for bundle in allBundles {
                let stricter = AgentTier.strictest(
                    resolve(bundle: bundle, domain: nil).tier,
                    confirmed.resolve(bundle: bundle, domain: nil).tier
                )
                if stricter != next.tier {
                    next.apps[bundle] = stricter
                }
            }
            // Sort domains from parent to subdomain (shorter first) so redundant child rules are only kept when needed.
            let allDomains = Set(domains.keys).union(confirmed.domains.keys).sorted {
                $0.utf8.count != $1.utf8.count ? $0.utf8.count < $1.utf8.count : $0 < $1
            }
            let probeBundles: [String?] = [nil] + allBundles.map(Optional.some)
            for domain in allDomains {
                let desired: [AgentTier] = probeBundles.map { b in
                    AgentTier.strictest(
                        resolve(bundle: b, domain: domain).tier,
                        confirmed.resolve(bundle: b, domain: domain).tier
                    )
                }
                let needsRule = zip(probeBundles, desired).contains { b, want in
                    next.resolve(bundle: b, domain: domain).tier != want
                }
                if needsRule, let target = desired.max() {
                    next.domains[domain] = target
                }
            }
            return next
        }
    }
}
