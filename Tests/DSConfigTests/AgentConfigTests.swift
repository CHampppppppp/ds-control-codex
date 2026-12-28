import XCTest
@testable import DSConfig

final class AgentConfigTests: XCTestCase {
    func testShippedDefaultsLeaveNoBytesInDifferencesOnly() throws {
        let shipped = Configuration.shipped
        XCTAssertEqual(shipped.agent.tier, .confirm)
        XCTAssertEqual(shipped.agent.apps, [:])
        XCTAssertEqual(shipped.agent.domains, [:])
        XCTAssertFalse(shipped.agent.speech)
        let diff = try JSONSerialization.jsonObject(with: shipped.encoded(differencesOnly: true)) as? [String: Any]
        XCTAssertNil(diff?["agent"], "unchanged agent block writes no bytes")
    }

    func testRoundTripAndValidation() throws {
        let raw = #"""
        {
          "schemaVersion": 1,
          "agent": {
            "tier": "guide",
            "apps": { "com.apple.Terminal": "guide", "com.apple.Notes": "direct" },
            "domains": { "github.com": "direct", "gist.github.com": "confirm", "localhost": "direct" },
            "speech": true
          }
        }
        """#
        let parsed = try Configuration.validated(Data(raw.utf8))
        XCTAssertEqual(parsed.agent.tier, .guide)
        XCTAssertEqual(parsed.agent.apps["com.apple.Terminal"], .guide)
        XCTAssertEqual(parsed.agent.apps["com.apple.Notes"], .direct)
        XCTAssertEqual(parsed.agent.domains["github.com"], .direct)
        XCTAssertEqual(parsed.agent.domains["gist.github.com"], .confirm)
        XCTAssertEqual(parsed.agent.domains["localhost"], .direct)
        XCTAssertTrue(parsed.agent.speech)

        let reencoded = try Configuration.validated(parsed.encoded(differencesOnly: true))
        XCTAssertEqual(reencoded.agent, parsed.agent)

        for bad in [
            #"{"schemaVersion":1,"agent":{"tier":"open"}}"#,
            #"{"schemaVersion":1,"agent":{"unknown":true}}"#,
            #"{"schemaVersion":1,"agent":{"apps":{"bad/bundle":"direct"}}}"#,
            #"{"schemaVersion":1,"agent":{"domains":{"GitHub.com":"direct"}}}"#,
            #"{"schemaVersion":1,"agent":{"domains":{"https://github.com":"direct"}}}"#,
            #"{"schemaVersion":1,"agent":{"domains":{"github.com:8080":"direct"}}}"#,
            #"{"schemaVersion":1,"agent":{"speech":"yes"}}"#,
        ] {
            XCTAssertThrowsError(try Configuration.validated(Data(bad.utf8)), bad) { error in
                let message = String(describing: error)
                XCTAssertTrue(message.contains("agent"), "\(bad) -> \(message)")
            }
        }
    }

    func testCanonicalDomainAndPageHostExtraction() {
        XCTAssertEqual(Configuration.Agent.canonicalDomain("  https://Gist.GitHub.com:443/user/123?a=1 "), "gist.github.com")
        XCTAssertEqual(Configuration.Agent.canonicalDomain("github.com./pulls"), "github.com")
        XCTAssertEqual(Configuration.Agent.canonicalDomain("localhost:3000/app"), "localhost")
        XCTAssertNil(Configuration.Agent.canonicalDomain(""))
        XCTAssertNil(Configuration.Agent.canonicalDomain("not a domain"))
        XCTAssertNil(Configuration.Agent.canonicalDomain("chrome://extensions"))

        XCTAssertEqual(Configuration.Agent.host(fromPageURL: "https://gist.github.com/abc"), "gist.github.com")
        XCTAssertEqual(Configuration.Agent.host(fromPageURL: "http://localhost:5173/index.html"), "localhost")
        XCTAssertNil(Configuration.Agent.host(fromPageURL: "chrome://settings"))
        XCTAssertNil(Configuration.Agent.host(fromPageURL: "about:blank"))
        XCTAssertNil(Configuration.Agent.host(fromPageURL: nil))
    }

    func testResolutionOrderSubdomainInheritanceAndDomainBeatsBrowserApp() {
        let agent = Configuration.Agent(
            tier: .confirm,
            apps: [
                "com.google.Chrome": .guide,
                "com.apple.Finder": .direct,
            ],
            domains: [
                "github.com": .direct,
                "billing.github.com": .guide,
                "sub.billing.github.com": .confirm,
            ]
        )

        // Domain beats Chrome's app rule when both match.
        XCTAssertEqual(
            agent.resolve(bundle: "com.google.Chrome", domain: "github.com"),
            .init(tier: .direct, source: .domain("github.com"))
        )
        // Subdomain inherits parent domain (`gist.github.com` -> `github.com`), still beating Chrome's app rule.
        XCTAssertEqual(
            agent.resolve(bundle: "com.google.Chrome", domain: "gist.github.com"),
            .init(tier: .direct, source: .domain("github.com"))
        )
        // Longest suffix match wins (`billing.github.com` > `github.com`, `sub.billing.github.com` > `billing.github.com`).
        XCTAssertEqual(
            agent.resolve(bundle: "com.google.Chrome", domain: "pay.billing.github.com"),
            .init(tier: .guide, source: .domain("billing.github.com"))
        )
        XCTAssertEqual(
            agent.resolve(bundle: "com.google.Chrome", domain: "sub.billing.github.com"),
            .init(tier: .confirm, source: .domain("sub.billing.github.com"))
        )
        // Boundary check: `notgithub.com` does NOT match `github.com`! Falls back to Chrome's app rule.
        XCTAssertEqual(
            agent.resolve(bundle: "com.google.Chrome", domain: "notgithub.com"),
            .init(tier: .guide, source: .app("com.google.Chrome"))
        )
        // Native app uses its bundle rule, or falls back to global.
        XCTAssertEqual(
            agent.resolve(bundle: "com.apple.Finder", domain: nil),
            .init(tier: .direct, source: .app("com.apple.Finder"))
        )
        XCTAssertEqual(
            agent.resolve(bundle: "com.apple.Notes", domain: nil),
            .init(tier: .confirm, source: .global)
        )
    }

    func testConfirmationGateStrictestLooserDetectionAndTightenedBaselineInvariant() {
        let confirmed = Configuration.Agent(
            tier: .confirm,
            apps: ["com.apple.Terminal": .guide, "com.apple.Notes": .direct],
            domains: ["bank.example.com": .guide, "docs.example.com": .direct]
        )
        // Candidate loosens global to direct, deletes Terminal's guide rule (loosening Terminal), and tightens Notes to confirm.
        let edited = Configuration.Agent(
            tier: .direct,
            apps: ["com.apple.Notes": .confirm],
            domains: ["bank.example.com": .confirm, "docs.example.com": .confirm]
        )

        // Effective tier always takes the stricter of configured and confirmed.
        let terminalEff = edited.effective(confirmed: confirmed, bundle: "com.apple.Terminal", domain: nil)
        XCTAssertEqual(terminalEff.effective, .guide)
        XCTAssertTrue(terminalEff.unconfirmed)

        let notesEff = edited.effective(confirmed: confirmed, bundle: "com.apple.Notes", domain: nil)
        XCTAssertEqual(notesEff.effective, .confirm, "tightening Notes from direct -> confirm takes effect immediately")
        XCTAssertFalse(notesEff.unconfirmed)

        let bankEff = edited.effective(confirmed: confirmed, bundle: "com.google.Chrome", domain: "pay.bank.example.com")
        XCTAssertEqual(bankEff.effective, .guide)
        XCTAssertTrue(bankEff.unconfirmed)

        let changes = edited.looserChanges(than: confirmed)
        XCTAssertTrue(changes.contains(.init(scope: .global, confirmed: .confirm, configured: .direct)))
        XCTAssertTrue(changes.contains(.init(scope: .app("com.apple.Terminal"), confirmed: .guide, configured: .direct)))
        XCTAssertTrue(changes.contains(.init(scope: .domain("bank.example.com"), confirmed: .guide, configured: .confirm)))
        XCTAssertFalse(changes.contains { $0.scope == .app("com.apple.Notes") })
        XCTAssertFalse(changes.contains { $0.scope == .domain("docs.example.com") })

        // Tightened baseline invariant across all probes: tightened.resolve == max(edited.resolve, confirmed.resolve)
        let tightened = edited.tightenedBaseline(from: confirmed)
        let bundles: [String?] = [nil, "com.apple.Terminal", "com.apple.Notes", "com.google.Chrome", "com.other.App"]
        let domains: [String?] = [nil, "bank.example.com", "pay.bank.example.com", "docs.example.com", "other.example.com"]
        for b in bundles {
            for d in domains {
                XCTAssertEqual(
                    tightened.resolve(bundle: b, domain: d).tier,
                    AgentTier.strictest(edited.resolve(bundle: b, domain: d).tier, confirmed.resolve(bundle: b, domain: d).tier),
                    "bundle=\(b ?? "nil") domain=\(d ?? "nil")"
                )
            }
        }

        // B4: deleting a looser domain rule while an unrelated app has `guide` must not pollute `tightened.domains`
        let baseWithSafari = Configuration.Agent(
            tier: .confirm,
            apps: ["com.apple.Safari": .guide],
            domains: ["a.com": .direct]
        )
        let deletedDomain = Configuration.Agent(
            tier: .confirm,
            apps: ["com.apple.Safari": .guide],
            domains: [:]
        )
        let b4Tightened = deletedDomain.tightenedBaseline(from: baseWithSafari)
        XCTAssertNil(b4Tightened.domains["a.com"], "unrelated Safari:guide must not create a ghost a.com:guide rule")
        XCTAssertEqual(b4Tightened.resolve(bundle: "com.google.Chrome", domain: "a.com").tier, .confirm)

        // B7: effectiveSource reflects the confirmed (stricter) rule source when unconfirmed
        let b7 = edited.effective(confirmed: confirmed, bundle: "com.apple.Terminal", domain: nil)
        XCTAssertTrue(b7.unconfirmed)
        XCTAssertEqual(b7.effectiveSource, .app("com.apple.Terminal"))
    }

    func testSharedDomainCasesMatchFixture() throws {
        struct Fixture: Decodable {
            struct Case: Decodable { let input: String; let expected: String? }
            let cases: [Case]
        }
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let fixtureURL = repoRoot.appendingPathComponent("Tests/Fixtures/agent-domain-cases.json")
        let data = try Data(contentsOf: fixtureURL)
        let fixture = try JSONDecoder().decode(Fixture.self, from: data)
        XCTAssertFalse(fixture.cases.isEmpty)
        for item in fixture.cases {
            XCTAssertEqual(
                Configuration.Agent.canonicalDomain(item.input),
                item.expected,
                "canonicalDomain(\(item.input.debugDescription))"
            )
        }
    }
}
