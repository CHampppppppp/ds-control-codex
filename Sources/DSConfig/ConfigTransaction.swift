import Foundation

/// Who made a change; recorded in the history with it.
package enum ConfigActor: String, CaseIterable {
    /// The settings page.
    case ui
    /// An imported Setup or Profile, a restored backup, the one-time move of the old settings.
    case `import`
    /// 恢复默认.
    case reset
    /// `revert <version>`.
    case revert
    /// An agent through the command line.
    case agent
    /// `config.json` changed on disk and was loaded.
    case file
    /// Back to factory settings.
    case factory
}

/// One changed value between two versions; `path` uses `/` (names have dots), `before` / `after` nil where absent.
package struct ConfigChange {
    package var path: [String]
    package var before: Any?
    package var after: Any?
    package var json: [String: Any] {
        var o: [String: Any] = ["path": path.joined(separator: "/")]
        if let before { o["before"] = before }
        if let after { o["after"] = after }
        return o
    }
}

/// The result of `plan`: what the operations would make, and nothing written.
package struct ConfigPlan {
    package var base: String
    package var ops: [ConfigOp]
    /// The hash a commit names this plan by: of `{base, ops}`.
    package var hash: String
    /// What an Agent calls it: the time it was made (`15:52:08`), in this App run; the same base and operations keep it.
    package var id: String = ""
    package var candidate: Configuration?
    /// The version the candidate would be.
    package var version: String?
    package var diff: [ConfigChange]
    package var problems: [ConfigProblem]
    package var warnings: [ConfigProblem]
    package var ok: Bool { problems.isEmpty && candidate != nil }
    package var json: [String: Any] {
        var o: [String: Any] = ["ok": ok, "base": base, "diff": diff.map(\.json),
                                "errors": problems.map(\.json), "warnings": warnings.map(\.json)]
        // Only a plan that passed can be committed by its name.
        if ok { o["plan"] = id.isEmpty ? hash : id }
        return o
    }
}

/// What a commit asks for. Either `ops` or `plan` (a hash `plan` returned).
package struct ConfigCommitRequest {
    package var base: String
    package var ops: [ConfigOp]?
    package var plan: String?
    package var opId: String?
    package var actor: ConfigActor
    package init(base: String, ops: [ConfigOp]? = nil, plan: String? = nil, opId: String? = nil, actor: ConfigActor) {
        self.base = base; self.ops = ops; self.plan = plan; self.opId = opId; self.actor = actor
    }
}

/// The layers of a commit: checked (the plan passed), written (`config.json` replaced), loaded (the App runs it).
package struct ConfigCommitResult {
    package var checked = false
    package var written = false
    package var loaded = false
    /// The same operation id with the same content was committed before: this is that commit.
    package var duplicate = false
    /// Nothing changed: no history line.
    package var unchanged = false
    package var before: String
    package var version: String
    package var seq: Int?
    /// A duplicate: the version that commit made (`version` is the one now).
    package var made: String?
    package var diff: [ConfigChange] = []
    package var problems: [ConfigProblem] = []
    package var warnings: [ConfigProblem] = []
    package init(before: String, version: String) { self.before = before; self.version = version }
    package var ok: Bool { problems.isEmpty && checked && (written || duplicate) && loaded }
    package var json: [String: Any] {
        var o: [String: Any] = ["ok": ok, "checked": checked, "written": written, "loaded": loaded, "duplicate": duplicate,
                                "unchanged": unchanged || !written, "before": before, "version": version, "diff": diff.map(\.json),
                                "errors": problems.map(\.json), "warnings": warnings.map(\.json),
                                "state": ["unchanged": !written || unchanged, "version": written || duplicate ? version : before]]
        if let seq { o["seq"] = seq }
        if let made { o["made"] = made }
        return o
    }
}

/// AC-CORE: every change to the configuration — the page's, an import's, a reset's, an agent's — goes through here:
/// planned on a copy, checked (validation, then `SafetyRules`), written by the caller, then recorded in the history.
/// Versions are content hashes (`Configuration.version`), so a commit names the version it was made against and is
/// refused as `STALE` when that is not the current one.
package final class ConfigTransaction {
    /// Changes when the safety or warning rules change: a history line says which rules checked it.
    package static var ruleVersion: String { (SafetyRules.all.map(\.name) + WarningRules.all.map(\.name)).joined(separator: ",") }
    package static let keptPlans = 32

    package let history: ConfigHistory?
    private let lock = NSLock()
    private var plans: [(String, ConfigPlan)] = []
    /// Plan hash → its name: the local time it was first made (`15:52:08`), ` (2)` for a second one in that second.
    private var planNames: [String: String] = [:]
    /// Operation id → the history line it made.
    private var done: [String: ConfigHistory.Entry] = [:]
    package var now: () -> Date = Date.init

    static let clock: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    package init(history: ConfigHistory?) {
        self.history = history
        for entry in (history?.taken ?? []) + (history?.all ?? []) { if let id = entry.opId { done[id] = entry } }
    }

    // MARK: Plan

    /// Runs `ops` on a copy of `current`. Writes nothing; the plan is kept (the last `keptPlans`) for a commit by hash.
    package func plan(_ current: Configuration, base: String, ops given: [ConfigOp]) -> ConfigPlan {
        var ops = given, origin = Array(given.indices), expansion: [ConfigProblem] = []
        do { (ops, origin) = try ToolSugar.expanding(given, on: current) } catch { expansion = ConfigProblem.from(error) }
        let hash = CanonicalJSON.hash(["base": base, "ops": ops.map(\.json)])
        var plan = ConfigPlan(base: base, ops: ops, hash: hash, candidate: nil, version: nil, diff: [], problems: [], warnings: [])
        if base != current.version {
            plan.problems = [Self.stale(base, current)]
        } else if !expansion.isEmpty {
            plan.problems = expansion
        } else {
            do {
                let candidate = try Self.run(ops, on: current)
                plan.candidate = candidate
                plan.version = candidate.version
                plan.diff = Self.diff(current.fileObject, candidate.fileObject)
                plan.warnings = WarningRules.warnings(current, candidate)
            } catch { plan.problems = ToolSugar.mapped(ConfigProblem.from(error), origin: origin, given: given.count) }
        }
        lock.lock(); defer { lock.unlock() }
        if planNames[hash] == nil {
            let time = Self.clock.string(from: now())
            // A plan that failed does not take a name from the next one.
            let taken = Set(plans.filter { $0.1.ok }.compactMap { planNames[$0.0] })
            var name = time, n = 1
            while taken.contains(name) { n += 1; name = "\(time) (\(n))" }
            planNames[hash] = name
        }
        plan.id = planNames[hash]!
        plans.removeAll { $0.0 == hash }
        plans.append((hash, plan))
        if plans.count > Self.keptPlans { plans.removeFirst(plans.count - Self.keptPlans) }
        return plan
    }

    /// Applies the operations in order and checks the result once; any failure refuses the whole batch.
    package static func run(_ ops: [ConfigOp], on current: Configuration) throws -> Configuration {
        try ToolSugar.checkActions(ops, on: current)
        var document = ConfigDocument(current), configuration = current
        // A batch's problem says which operation it is at (0-based).
        func at(_ index: Int, _ problems: [ConfigProblem]) -> ConfigProblems {
            ConfigProblems(problems.map { var p = $0; if ops.count > 1, p.op == nil { p.op = index }; return p })
        }
        for (index, op) in ops.enumerated() {
            do { try op.apply(to: &document, configuration: configuration) } catch let problem as ConfigProblem { throw at(index, [problem]) }
            catch { throw at(index, ConfigProblem.from(error, ref: op.ref)) }
            // Later operations name what earlier ones made; a state in between may not pass yet.
            if let next = try? Configuration.validated(document.data) { configuration = next }
        }
        var candidate: Configuration
        do { candidate = try Configuration.validated(document.data) } catch {
            var problems = ConfigProblem.from(error, ref: ops.count == 1 ? ops[0].ref : nil)
            if ops.count > 1, let index = firstFailing(ops, on: current, like: problems) {
                problems = problems.map { var p = $0; p.op = index; p.ref = p.ref ?? ops[index].ref; return p }
            }
            throw ConfigProblems(problems)
        }
        candidate.trash = current.trash
        candidate.editedAt = current.editedAt
        return candidate
    }

    /// The first operation after which the batch fails with the same reasons and keeps failing: the one to look at.
    static func firstFailing(_ ops: [ConfigOp], on current: Configuration, like problems: [ConfigProblem]) -> Int? {
        let reasons = Set(problems.map(\.reason))
        var document = ConfigDocument(current), configuration = current, first: Int?
        for (index, op) in ops.enumerated() {
            guard (try? op.apply(to: &document, configuration: configuration)) != nil else { return first ?? index }
            do { configuration = try Configuration.validated(document.data); first = nil } catch {
                if first == nil, !reasons.isDisjoint(with: ConfigProblem.from(error).map(\.reason)) { first = index }
            }
        }
        return first
    }

    // MARK: Commit

    /// A commit checked and ready for the caller to write.
    package struct Staged {
        package var request: ConfigCommitRequest
        package var requestHash: String
        package var ops: [[String: Any]]
        package var before: Configuration
        package var candidate: Configuration
        package var diff: [ConfigChange]
        package var warnings: [ConfigProblem]
        package var unchanged: Bool { before.version == candidate.version }
    }
    package enum Stage {
        case ready(Staged)
        /// Refused, or (`duplicate`) already done: nothing to write.
        case finished(ConfigCommitResult)
    }

    /// Checks a request against `current`: the operation id, the base, then the plan.
    package func stage(_ request: ConfigCommitRequest, current: Configuration) -> Stage {
        let version = current.version
        func refused(_ problems: [ConfigProblem], checked: Bool = false) -> Stage {
            var result = ConfigCommitResult(before: version, version: version)
            result.checked = checked; result.problems = problems
            return .finished(result)
        }
        var ops = request.ops ?? [], origin = Array(ops.indices), given = ops.count
        if let hash = request.plan {
            // By its name, `last` (the newest plan that passed), or its hash.
            lock.lock()
            let kept = hash == "last" ? plans.last { $0.1.ok }?.1 : plans.last { $0.0 == hash || $0.1.id == hash }?.1
            lock.unlock()
            guard let kept, kept.base == request.base else { return refused([.init(.planNotFound, rule: "transaction.plan", ref: hash)]) }
            ops = kept.ops; origin = Array(ops.indices); given = ops.count
        }
        if request.plan == nil {
            do { (ops, origin) = try ToolSugar.expanding(ops, on: current) } catch { return refused(ConfigProblem.from(error)) }
        }
        let opsJSON = ops.map(\.json)
        // What the caller asked for, before the tool expanded it: a retry is the same request even when the shortcut
        // macros it makes would get other numbers now.
        let asked = request.plan == nil ? (request.ops ?? []).map(\.json) : opsJSON
        let requestHash = CanonicalJSON.hash(["base": request.base, "ops": asked, "actor": request.actor.rawValue])
        if let id = request.opId, let entry = duplicate(id) {
            guard entry.request == requestHash || entry.request == CanonicalJSON.hash(["base": request.base, "ops": opsJSON, "actor": request.actor.rawValue])
            else { return refused([.init(.opIdConflict, rule: "transaction.opId", ref: id)]) }
            // The reply carries the version now; `before` and `seq` are the commit's own.
            var result = ConfigCommitResult(before: entry.parent, version: version)
            // Written then, not now: this call wrote nothing.
            result.checked = true; result.loaded = entry.after == version || stillInEffect(entry, current)
            result.duplicate = true; result.seq = entry.seq; result.made = entry.after
            if !result.loaded { result.problems = [Self.replaced(entry, current)] }
            return .finished(result)
        }
        guard request.base == version else { return refused([Self.stale(request.base, current)]) }
        do {
            let candidate = try Self.run(ops, on: current)
            return .ready(Staged(request: request, requestHash: requestHash, ops: opsJSON, before: current, candidate: candidate,
                                 diff: Self.diff(current.fileObject, candidate.fileObject),
                                 warnings: WarningRules.warnings(current, candidate)))
        } catch { return refused(ToolSugar.mapped(ConfigProblem.from(error), origin: origin, given: given)) }
    }

    /// An App write: a whole candidate built and checked by the caller. Recorded as the top-level `set` / `unset`
    /// operations that turn `current` into it, so the history and a revert see it like any other commit; the candidate
    /// itself is what gets written, exactly as before.
    package func stage(_ candidate: Configuration, current: Configuration, actor: ConfigActor) -> Stage {
        let ops = Self.changeOps(from: current, to: candidate)
        let opsJSON = ops.map(\.json), base = current.version
        let request = ConfigCommitRequest(base: base, ops: ops, actor: actor)
        do { try SafetyRules.check(candidate) } catch {
            var result = ConfigCommitResult(before: base, version: base)
            result.problems = ConfigProblem.from(error)
            return .finished(result)
        }
        return .ready(Staged(request: request, requestHash: CanonicalJSON.hash(["base": base, "ops": opsJSON, "actor": actor.rawValue]),
                             ops: opsJSON, before: current, candidate: candidate,
                             diff: Self.diff(current.fileObject, candidate.fileObject),
                             warnings: WarningRules.warnings(current, candidate)))
    }

    /// The caller wrote `staged.candidate` (and loaded it, when `loaded`): the history gets its line.
    @discardableResult
    package func record(_ staged: Staged, loaded: Bool = true) -> ConfigCommitResult {
        var result = ConfigCommitResult(before: staged.before.version, version: staged.candidate.version)
        result.checked = true; result.written = true; result.loaded = loaded
        result.diff = staged.diff; result.warnings = staged.warnings
        result.unchanged = staged.unchanged
        guard !staged.unchanged || staged.request.opId != nil else { return result }
        lock.lock(); defer { lock.unlock() }
        let seq = history?.nextSeq ?? ((done.values.map(\.seq).max() ?? 0) + 1)
        let entry = ConfigHistory.Entry(seq: seq, time: ISO8601DateFormatter().string(from: now()), actor: staged.request.actor.rawValue,
                                        opId: staged.request.opId, request: staged.requestHash, parent: result.before,
                                        after: result.version, ruleVersion: Self.ruleVersion,
                                        ops: ConfigHistory.small(staged.ops, after: result.version))
        if let id = staged.request.opId { done[id] = entry }
        if !staged.unchanged {
            history?.append(entry, versions: [result.before: staged.before.fileObject, result.version: staged.candidate.fileObject])
        } else {
            history?.take(entry)
        }
        result.seq = seq
        return result
    }

    /// Plan, write, record in one call: `write` replaces `config.json` and loads it (false when it could not load).
    package func commit(_ request: ConfigCommitRequest, current: Configuration, write: (Configuration) throws -> Bool) -> ConfigCommitResult {
        switch stage(request, current: current) {
        case .finished(let result): return result
        case .ready(let staged):
            if staged.unchanged {
                var result = record(staged)
                result.written = true; result.loaded = true
                return result
            }
            let loaded: Bool
            do { loaded = try write(staged.candidate) } catch {
                var result = ConfigCommitResult(before: staged.before.version, version: staged.before.version)
                result.checked = true
                result.problems = [.init(.invalidValue, rule: "transaction.write", reason: String(describing: error))]
                return result
            }
            return record(staged, loaded: loaded)
        }
    }

    /// A new commit whose content is `version`'s (the history keeps every line; nothing is removed).
    package func revert(to version: String, current: Configuration, opId: String? = nil) -> Stage {
        var result = ConfigCommitResult(before: current.version, version: current.version)
        guard let content = history?.version(version), let data = try? JSONSerialization.data(withJSONObject: content) else {
            result.problems = [.init(.versionNotFound, rule: "history.version", ref: version)]
            return .finished(result)
        }
        // AC-SAFE: a version that is there but no longer passes (an asset it names is gone) says why, not "not found".
        var target: Configuration
        do { target = try Configuration.validated(data) } catch {
            result.checked = true; result.problems = ConfigProblem.from(error)
            return .finished(result)
        }
        target.trash = current.trash; target.editedAt = current.editedAt
        let ops = Self.changeOps(from: current, to: target)
        return stage(ConfigCommitRequest(base: current.version, ops: ops, opId: opId, actor: .revert), current: current)
    }

    /// The content running now is not the last one the history recorded (the file changed while the App was not
    /// running, or a history line was lost): record it as an outside change, so every version has a number
    /// (`ToolVersions`). True when a line was added.
    @discardableResult
    package func observe(_ current: Configuration) -> Bool {
        guard let history, let last = history.all.last, last.after != current.version else { return false }
        let ops: [ConfigOp]
        if let content = history.version(last.after), let data = try? JSONSerialization.data(withJSONObject: content),
           let before = try? Configuration.validated(data) {
            ops = Self.changeOps(from: before, to: current)
        } else { ops = [] }
        let opsJSON = ops.map(\.json)
        lock.lock(); defer { lock.unlock() }
        guard history.all.last?.after != current.version else { return false }
        let entry = ConfigHistory.Entry(seq: history.nextSeq, time: ISO8601DateFormatter().string(from: now()), actor: ConfigActor.file.rawValue,
                                        opId: nil, request: CanonicalJSON.hash(["base": last.after, "ops": opsJSON, "actor": "file"]),
                                        parent: last.after, after: current.version, ruleVersion: Self.ruleVersion,
                                        ops: ConfigHistory.small(opsJSON, after: current.version))
        history.append(entry, versions: [current.version: current.fileObject])
        return true
    }

    // MARK: Helpers

    package func duplicate(_ opId: String) -> ConfigHistory.Entry? { lock.lock(); defer { lock.unlock() }; return done[opId] }

    /// Whether every value a commit wrote is still what the configuration has, after later commits that changed other
    /// things: then it is done and in effect, not replaced.
    func stillInEffect(_ entry: ConfigHistory.Entry, _ current: Configuration) -> Bool {
        guard let a = history?.version(entry.parent), let b = history?.version(entry.after) else { return false }
        let now = ConfigDocument(current), changes = Self.diff(a, b)
        func text(_ v: Any?) -> String { v.map { CanonicalJSON.encode($0) } ?? "nil" }
        return !changes.isEmpty && changes.allSatisfy { text(now.value(at: $0.path)) == text($0.after) }
    }

    static func stale(_ base: String, _ current: Configuration) -> ConfigProblem {
        if base == "current" {
            // Not a version anyone read: it would pass whatever changed in between (BA I4).
            return .init(.baseNotRead, rule: "transaction.base.current", ref: base,
                         reason: L10n.t("app.configTransaction.baseCurrent.error"),
                         next: L10n.t("app.configTransaction.baseCurrent.hint", ["version": current.version]),
                         values: ["version": current.version])
        }
        return .init(.stale, rule: "transaction.base", ref: base, values: ["version": current.version])
    }
    /// A retried operation id whose commit happened but was replaced since: done, so not to be redone.
    static func replaced(_ entry: ConfigHistory.Entry, _ current: Configuration) -> ConfigProblem {
        .init(.replaced, rule: "transaction.opId.replaced", ref: entry.opId, values: ["version": current.version])
    }

    /// The operations the history records for a change the App made from a whole configuration (a page edit, a
    /// revert, an outside edit): one `set` or `unset` per value that differs, so `log` reads "slot l2 of Chrome's
    /// Profile → zoomOut" instead of the whole `apps` object. Used only when applying them to `a` gives exactly `b`
    /// and there are few enough to read; otherwise one per top-level key (`topLevelOps`), which always does.
    package static func changeOps(from a: Configuration, to b: Configuration) -> [ConfigOp] {
        let before = ConfigDocument(a), after = ConfigDocument(b)
        // A thing made or removed whole (a Profile, a macro) is one operation, not one per field inside it.
        var changes: [ConfigChange] = []
        func walk(_ x: Any?, _ y: Any?, _ path: [String]) {
            if let x = x as? [String: Any], let y = y as? [String: Any] {
                for key in Set(x.keys).union(y.keys).sorted() { walk(x[key], y[key], path + [key]) }
            } else if (x.map { CanonicalJSON.encode($0) }) != (y.map { CanonicalJSON.encode($0) }) {
                changes.append(.init(path: path, before: x, after: y))
            }
        }
        walk(before.root, after.root, [])
        guard !changes.isEmpty, changes.count <= 40 else { return topLevelOps(from: a, to: b) }
        let ops: [ConfigOp] = changes.map { change in
            if let value = change.after { return .set(ref: .global, field: change.path, value: value) }
            return .unset(ref: .global, field: change.path)
        }
        var document = before
        for op in ops {
            guard (try? op.apply(to: &document, configuration: a)) != nil else { return topLevelOps(from: a, to: b) }
        }
        return CanonicalJSON.encode(document.root) == CanonicalJSON.encode(after.root) ? ops : topLevelOps(from: a, to: b)
    }

    /// `set(global, <key>)` for each top-level key that differs, `unset(global, <key>)` for each that went.
    package static func topLevelOps(from a: Configuration, to b: Configuration) -> [ConfigOp] {
        let before = ConfigDocument(a).root, after = ConfigDocument(b).root
        return Set(before.keys).union(after.keys).sorted().compactMap { key in
            if let value = after[key] {
                return CanonicalJSON.encode(value) == CanonicalJSON.encode(before[key]) ? nil : .set(ref: .global, field: [key], value: value)
            }
            return .unset(ref: .global, field: [key])
        }
    }

    /// Every value that differs between two file contents, deepest first named by its path.
    package static func diff(_ a: [String: Any], _ b: [String: Any]) -> [ConfigChange] {
        var out: [ConfigChange] = []
        func walk(_ x: Any?, _ y: Any?, _ path: [String]) {
            if x is [String: Any] || y is [String: Any], x == nil || x is [String: Any], y == nil || y is [String: Any] {
                // An empty object made or removed (a new Profile, before anything is set in it) is a change too.
                if (x == nil) != (y == nil), ((x ?? y) as? [String: Any])?.isEmpty == true { out.append(.init(path: path, before: x, after: y)); return }
                let x = x as? [String: Any] ?? [:], y = y as? [String: Any] ?? [:]
                for key in Set(x.keys).union(y.keys).sorted() { walk(x[key], y[key], path + [key]) }
                return
            }
            if CanonicalJSON.encode(x) != CanonicalJSON.encode(y) { out.append(.init(path: path, before: x, after: y)) }
        }
        walk(a, b, [])
        return out
    }
}
