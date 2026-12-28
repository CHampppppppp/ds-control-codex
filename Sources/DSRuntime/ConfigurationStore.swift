import DSBase
import DSConfig
import Foundation

package final class ConfigurationStore {
    /// What the page sends back to say which configuration it edited. AC-CORE: `counter` is the local counter — it
    /// moves on every commit, a change of the cards alone (trash, edit times) included, so two quick card writes are
    /// still told apart although `version`, the content hash of `config.json` (`Configuration.version`, the base an
    /// agent's commit names), stays the same. `sessionID` tells one run of the App from the next.
    package struct Revision:Equatable {
        package let sessionID:String
        package let counter:Int
        package var version:String=""
        package var object:[String:Any] {["sessionID":sessionID,"counter":counter,"version":version]}
        package init(sessionID:String,counter:Int,version:String="") {self.sessionID=sessionID;self.counter=counter;self.version=version}
        /// The page's copy is current when it names this run and this counter (the version follows the counter).
        package static func == (a:Revision,b:Revision) -> Bool {a.sessionID==b.sessionID && a.counter==b.counter}
    }
    package enum Failure:String,Error {
        case busy="BUSY", stale="STALE_CONFIG", io="IO_ERROR", releasePending="RELEASE_PENDING", unavailable="UNAVAILABLE"
    }
    package enum Phase:String {case idle,preparing,releasing,committing,cleanupPending}
    package private(set) var current:Configuration
    package private(set) var revision:Revision
    package private(set) var phase=Phase.idle
    package private(set) var source:String
    package private(set) var diagnostics:[[String:String]]=[]
    package let path:String
    package let files:ConfigurationFileSystem
    /// AC-CORE: every write goes through it (checked, written here, recorded in the history).
    package let transaction:ConfigTransaction
    package let worker=DispatchQueue(label:"dscontrol.configuration-files")
    package var record:(AppLogEvent)->Void = {_ in}
    private var stopped=false
    package init(current:Configuration,path:String,source:String="builtIn",files:ConfigurationFileSystem = .init(),
         transaction:ConfigTransaction = .init(history:nil)) {
        self.current=current;self.path=path;self.source=source;self.files=files;self.transaction=transaction
        revision=Revision(sessionID:UUID().uuidString,counter:0,version:current.version)
    }
    /// A checked commit and its staged files.
    package struct Pending {
        package let prepared:Prepared
        package let staged:ConfigTransaction.Staged
    }
    /// The App's writes (the page, reset, import): the whole candidate, staged through the transaction.
    package func prepare(_ candidate:Configuration,over base:Configuration,reset:Bool=false,actor:ConfigActor) throws -> Pending {
        try Self.pending(candidate,over:base,path:path,reset:reset,actor:actor,files:files,transaction:transaction)
    }
    package static func pending(_ candidate:Configuration,over base:Configuration,path:String,reset:Bool=false,actor:ConfigActor,
                        files:ConfigurationFileSystem,transaction:ConfigTransaction) throws -> Pending {
        let data=try candidate.encoded(differencesOnly:true)
        guard try Configuration.validated(data)==candidate else {throw Failure.io}
        switch transaction.stage(candidate,current:base,actor:actor) {
        case .finished(let refused):throw ConfigProblems(refused.problems)
        case .ready(let staged):return Pending(prepared:try Prepared(path:path,candidate:candidate,reset:reset,files:files),staged:staged)
        }
    }
    /// AC-CORE: a write made before the store exists (the one-time move of the old settings at launch), through the
    /// same transaction and into the same history.
    package static func commitAtLaunch(_ candidate:Configuration,over base:Configuration,path:String,actor:ConfigActor,
                               transaction:ConfigTransaction,files:ConfigurationFileSystem = .init()) throws {
        let pending=try pending(candidate,over:base,path:path,actor:actor,files:files,transaction:transaction)
        try pending.prepared.commit()
        transaction.record(pending.staged)
    }
    package func beginRefresh() throws {
        guard !stopped else {throw Failure.unavailable}
        guard phase == .idle else {throw Failure.busy}
        phase = .preparing
    }
    package func readForRefresh(_ completion:@escaping (Result<Prepared,Error>)->Void) {
        worker.async { [self] in
            let result=Result {try Prepared(path:path,candidate:nil,reset:false,files:files,readOnly:true)}
            AppEngine.loop.post {completion(result)}
        }
    }
    package func refreshReleasing() {phase = .releasing}
    package func rejectedReload(_ error:Error) {diagnostics=Configuration.fieldErrors(error)}
    /// The caller has confirmed releases. This segment cannot yield to callbacks.
    package func publishReload(_ prepared:Prepared,publish:()->Void) throws {
        guard !stopped else {throw Failure.unavailable}
        phase = .committing
        try prepared.commit()
        // AC-CORE: a change made in the file itself is a commit too (actor `file`).
        if prepared.candidate.version != current.version,
           case .ready(let staged)=transaction.stage(prepared.candidate,current:current,actor:.file) {transaction.record(staged)}
        current=prepared.candidate;source=prepared.source;diagnostics=[]
        revision=Revision(sessionID:revision.sessionID,counter:revision.counter+1,version:current.version)
        AssetHashes.shared.remember(current)
        publish()
        phase = .preparing // Refresh still owns the global mutation token while discovery settles.
    }
    package func endRefresh(cleanupPending:Bool=false) {phase = cleanupPending ? .cleanupPending:.idle}
    package func stop() {stopped=true}
    package func apply(_ data:Data,expectedRevision:Revision,runtime:ConnectionRuntime,completion:@escaping (Result<Configuration,Error>)->Void) {
        mutate(expectedRevision:expectedRevision,runtime:runtime,prepare:{base in
            try self.prepare(Configuration.validated(data,complete:true),over:base,actor:.ui)
        },completion:configuration(completion))
    }
    /// AC-SAFE (design 6): the page's 恢复默认 — the chosen blocks back to the shipped default, the rest untouched.
    package func reset(blocks:Set<ResetBlock>,expectedRevision:Revision,runtime:ConnectionRuntime,completion:@escaping (Result<Configuration,Error>)->Void) {
        mutate(expectedRevision:expectedRevision,runtime:runtime,prepare:{base in
            let next=try base.resetting(blocks);return try self.prepare(next,over:base,reset:next == .shipped,actor:.reset)
        },completion:configuration(completion))
    }
    /// AC-SAFE: the same reset for a commit against a base version (`dsctl reset <block>…`, AC-CLI): a retried op id
    /// answers as before, refused with `STALE` when `base` is not the current version, with `UNKNOWN_REF` for a block name (`ResetBlock.parse`), with the
    /// validator's problems when the result does not pass; otherwise written, loaded and recorded under `actor`.
    package func reset(blocks:Set<ResetBlock>,base:String,opId:String?=nil,actor:ConfigActor = .reset,runtime:ConnectionRuntime,
               completion:@escaping (ConfigCommitResult)->Void) {
        precondition(AppEngine.loop.isOnEngine)
        let refused={ (problems:[ConfigProblem]) in
            var result=ConfigCommitResult(before:self.current.version,version:self.current.version)
            result.problems=problems;completion(result)
        }
        // A stale base and a retried op id are the transaction's to answer, as for every commit.
        do {
            commit(try transaction.resetRequest(blocks,base:base,current:current,opId:opId,actor:actor),runtime:runtime,completion:completion)
        } catch {refused(ConfigProblem.from(error))}
    }
    /// AC-SAFE: 恢复出厂设置 once confirmed on the controller (`FactoryReset`): the shipped configuration, `config.json`
    /// removed as a reset does, `actor` factory. Only the deleted cards and edit times stay — they live in `local.json`,
    /// which a factory reset keeps as it is.
    /// `backup` is the backup made just before (`SetupImporter.makeBackup`): the way back, because `assets/` goes after
    /// this commit and a version naming an asset can no longer be reverted to (`safety.assets`).
    package func factoryReset(runtime:ConnectionRuntime,backup:String?=nil,completion:@escaping (Result<Configuration,Error>)->Void) {
        let before=current.version
        mutate(expectedRevision:revision,runtime:runtime,prepare:{base in
            var next=Configuration.shipped;next.trash=base.trash;next.editedAt=base.editedAt
            return try self.prepare(next,over:base,reset:true,actor:.factory)
        },completion:configuration { [self] result in
            if case .success=result,let backup {factoryBackups[before]=backup}
            completion(result)
        })
    }
    /// Versions a factory reset replaced, and the backup made just before it (this launch; the history still says which
    /// versions came before a factory reset after a relaunch).
    package private(set) var factoryBackups:[String:String]=[:]
    /// AC-SAFE: a revert to a version from before a factory reset, refused because its assets are gone, points at the
    /// backup (which holds the whole `assets/`) instead of 「重新添加这个素材」.
    private func pointingAtTheBackup(_ result:ConfigCommitResult,target:String) -> ConfigCommitResult {
        guard !result.ok,let content=transaction.history?.version(target) else {return result}
        // The assets that version names and that are gone now (read at parse time, or `safety.assets` at commit).
        let missing=Configuration.assetPaths(in:content).filter {(try? Assets.shared.check($0)) == nil}
        guard !missing.isEmpty else {return result}
        let backup=factoryBackups[target]
        guard backup != nil || (transaction.history?.all ?? []).contains(where:{$0.actor==ConfigActor.factory.rawValue && $0.parent==target})
        else {return result}
        let aboutAssets={ (p:ConfigProblem) in p.rule=="safety.assets" || missing.contains {p.reason.contains($0) || (p.path ?? "").hasSuffix("image")}}
        let all = !result.problems.contains(where:aboutAssets)
        var pointed=result
        pointed.problems=result.problems.map { problem in
            guard all || aboutAssets(problem) else {return problem}
            var p=problem
            p.next=backup.map {L10n.t("app.configTransaction.safety.assets.factory.hint",["backup":$0])}
                ?? L10n.t("app.configTransaction.safety.assets.factoryUnknown.hint")
            return p
        }
        return pointed
    }

    // MARK: AC-SAFE · config.json changed from outside the App (`ConfigWatcher`)

    /// The last change found in `config.json` (loaded or refused), for `status` and the diagnostics page.
    package private(set) var lastExternalChange:ExternalChange?
    /// A reload from the file is reading or loading. A page or agent write that comes meanwhile waits for it (up to
    /// `reloadWait`) and then runs against whatever is current, so the normal revision / base check decides — rather
    /// than answering BUSY for a read the user never started.
    private var reloading=false
    private var waitingForReload:[()->Void]=[]
    package static var reloadWait=1.0
    package enum ReloadOutcome:Equatable {case loaded,rejected,unchanged,busy,unreadable}
    /// What `status` reports (AC-CLI reads this; never reshaped there).
    package func status() -> ConfigStatus {
        ConfigStatus(warnings:WarningRules.current(current),lastExternalChange:lastExternalChange,historyError:transaction.history?.lastError)
    }
    /// Reads `config.json` again after the watcher saw it change: through the same checks as every write (validation,
    /// conflicts, safety rules); loaded and recorded (actor `file`) when it passes, the running configuration kept and
    /// the reasons in `diagnostics` when it does not. The App's own writes come back as the version already running
    /// (`unchanged`). Unlike 刷新连接 it leaves the controller connection alone.
    package func reloadFromFile(runtime:ConnectionRuntime,at now:Date=AppEngine.clock.wallNow,completion:@escaping (ReloadOutcome)->Void) {
        precondition(AppEngine.loop.isOnEngine)
        guard !stopped,!runtime.isStopped else {completion(.busy);return}
        guard phase == .idle else {completion(.busy);return}
        phase = .preparing
        reloading=true
        let completion={ [self] (outcome:ReloadOutcome) in
            reloading=false
            completion(outcome)
            let waiting=waitingForReload;waitingForReload=[]
            waiting.forEach {$0()}
        }
        worker.async { [self] in
            let result=Result {try Prepared(path:path,candidate:nil,reset:false,files:files,readOnly:true)}
            AppEngine.loop.post { [self] in
                guard !stopped,!runtime.isStopped else {phase = .idle;completion(.busy);return}
                let refuse={ (error:Error) in
                    self.phase = .idle
                    self.diagnostics=Configuration.fieldErrors(error)
                    self.lastExternalChange=ExternalChange(at:now,accepted:false,version:nil,problems:ConfigProblem.from(error))
                    self.record(.configRejected)
                    completion(.rejected)
                }
                let prepared:Prepared
                switch result {
                case .failure(let error) where error is Failure:phase = .idle;completion(.unreadable);return
                case .failure(let error):refuse(error);return
                case .success(let value):prepared=value
                }
                guard prepared.candidate.version != current.version else {phase = .idle;completion(.unchanged);return}
                let staged:ConfigTransaction.Staged
                switch transaction.stage(prepared.candidate,current:current,actor:.file) {
                case .finished(let refused):refuse(ConfigProblems(refused.problems));return
                case .ready(let value):staged=value
                }
                do {try prepared.verify()} catch {phase = .idle;completion(.unreadable);return}
                let publish=runtime.configurationPublication(prepared.candidate)
                phase = .releasing
                guard runtime.pauseConfiguration() else {
                    phase = .cleanupPending
                    runtime.onConfigurationCleanup={ [weak self,weak runtime] in self?.phase = .idle;runtime?.resumeConfiguration()}
                    completion(.busy);return
                }
                do {phase = .committing;try prepared.commit()} catch {phase = .idle;runtime.resumeConfiguration();completion(.unreadable);return}
                current=prepared.candidate;source=prepared.source;diagnostics=[]
                revision=Revision(sessionID:revision.sessionID,counter:revision.counter+1,version:current.version)
                publish()
                phase = .idle
                runtime.resumeConfiguration()
                transaction.record(staged)
                AssetHashes.shared.remember(current)
                lastExternalChange=ExternalChange(at:now,accepted:true,version:current.version,problems:[])
                record(.configApplied)
                completion(.loaded)
            }
        }
    }
    /// CFG-SETUP: a whole configuration built and checked elsewhere (an imported Setup or Profile, a backup being
    /// restored), written through the same transaction as `apply`: checked again here, atomic rename, hot reload.
    package func replace(_ candidate:Configuration,expectedRevision:Revision,runtime:ConnectionRuntime,actor:ConfigActor = .import,
                 completion:@escaping (Result<Configuration,Error>)->Void) {
        mutate(expectedRevision:expectedRevision,runtime:runtime,prepare:{base in try self.prepare(candidate,over:base,actor:actor)},
               completion:configuration(completion))
    }
    /// AC-CORE: an agent's commit (operations or a plan hash, against a base version). Refused without touching
    /// anything when the operation id, the base or a check says no; otherwise written and loaded like the page's.
    package func commit(_ request:ConfigCommitRequest,runtime:ConnectionRuntime,completion:@escaping (ConfigCommitResult)->Void) {
        precondition(AppEngine.loop.isOnEngine)
        switch transaction.stage(request,current:current) {
        case .finished(let result):completion(result)
        case .ready(let staged):run(staged,runtime:runtime,completion:completion)
        }
    }
    /// A new commit with `version`'s content.
    package func revert(to version:String,opId:String?=nil,runtime:ConnectionRuntime,completion:@escaping (ConfigCommitResult)->Void) {
        precondition(AppEngine.loop.isOnEngine)
        let completion={ [self] (result:ConfigCommitResult) in completion(pointingAtTheBackup(result,target:version))}
        switch transaction.revert(to:version,current:current,opId:opId) {
        case .finished(let result):completion(result)
        case .ready(let staged):run(staged,runtime:runtime,completion:completion)
        }
    }
    private func run(_ staged:ConfigTransaction.Staged,runtime:ConnectionRuntime,completion:@escaping (ConfigCommitResult)->Void) {
        // AC-RED H6 (I8): a commit that changes nothing touches no file. Rewriting would drop what `config.json` holds
        // now (a refused hand edit the user may still want) and `local.json` for nothing; the op id is still taken.
        if staged.unchanged {completion(transaction.record(staged));return}
        let refused={ (problems:[ConfigProblem]) -> ConfigCommitResult in
            var result=ConfigCommitResult(before:staged.before.version,version:self.current.version)
            result.checked=true;result.problems=problems;return result
        }
        mutate(expectedRevision:revision,runtime:runtime,prepare:{ [path,files] base in
            guard base.version==staged.before.version else {throw ConfigProblems([.init(.stale,rule:"transaction.base",ref:staged.before.version)])}
            return Pending(prepared:try Prepared(path:path,candidate:staged.candidate,reset:false,files:files),staged:staged)
        }) { result in
            switch result {
            case .success(let done):completion(done)
            case .failure(let error as ConfigProblems):completion(refused(error.list))
            case .failure(let error):
                completion(refused([.init(error as? Failure == .stale ? .stale:.invalidValue,rule:"transaction.write",reason:String(describing:error))]))
            }
        }
    }
    /// The page's calls answer with the configuration now running, as before.
    private func configuration(_ completion:@escaping (Result<Configuration,Error>)->Void) -> (Result<ConfigCommitResult,Error>)->Void {
        { [self] result in completion(result.map {_ in current})}
    }
    private func mutate(expectedRevision:Revision,runtime:ConnectionRuntime,prepare:@escaping (Configuration) throws -> Pending,
                        completion:@escaping (Result<ConfigCommitResult,Error>)->Void) {
        precondition(AppEngine.loop.isOnEngine)
        let sink=completion
        let completion:(Result<ConfigCommitResult,Error>)->Void = { [self] result in
            switch result {case .success:record(.configApplied);case .failure:record(.configRejected)}
            sink(result)
        }
        guard !stopped,!runtime.isStopped else {completion(.failure(Failure.unavailable));return}
        if phase != .idle,reloading {
            final class Once {var done=false}
            let once=Once()
            waitingForReload.append { [self] in
                guard !once.done else {return};once.done=true
                mutate(expectedRevision:expectedRevision,runtime:runtime,prepare:prepare,completion:sink)
            }
            AppEngine.loop.schedule(after: Self.reloadWait) {
                guard !once.done else {return};once.done=true
                completion(.failure(Failure.busy))
            }
            return
        }
        guard phase == .idle else {completion(.failure(Failure.busy));return}
        guard expectedRevision==revision else {completion(.failure(Failure.stale));return}
        phase = .preparing
        let base=current
        worker.async {
            let result=Result {try prepare(base)}
            AppEngine.loop.post { [self] in
                guard !stopped,!runtime.isStopped else {phase = .idle;completion(.failure(Failure.unavailable));return}
                do {
                    let pending=try result.get(),prepared=pending.prepared
                    guard expectedRevision==revision else {throw Failure.stale}
                    try prepared.verify()
                    // Snapshot user switches at this freeze boundary, not during file preparation.
                    let publish=runtime.configurationPublication(prepared.candidate)
                    phase = .releasing
                    guard runtime.pauseConfiguration() else {
                        phase = .cleanupPending
                        runtime.onConfigurationCleanup={ [weak self,weak runtime] in
                            self?.phase = .idle;runtime?.resumeConfiguration()
                        }
                        completion(.failure(Failure.releasePending));return
                    }
                    do {
                        phase = .committing
                        try prepared.commit()
                    } catch {
                        phase = .idle;runtime.resumeConfiguration();completion(.failure(error));return
                    }
                    // Linearization segment: no yielding, fallible work, or external callbacks.
                    current=prepared.candidate
                    diagnostics=[]
                    source=prepared.reset ? "builtIn":"file"
                    revision=Revision(sessionID:revision.sessionID,counter:revision.counter+1,version:current.version)
                    publish()
                    phase = .idle
                    runtime.resumeConfiguration()
                    // The history line is queued, never waited for (best effort; `transaction.history?.lastError`).
                    let done=transaction.record(pending.staged)
                    AssetHashes.shared.remember(current)   // AC-SAFE: `warning.assetChanged` compares with this
                    completion(.success(done))
                } catch {phase = .idle;completion(.failure(error))}
            }
        }
    }

    /// AC-COVER B1: the build every save records in `writtenBy` (`0.4.5 / 20261130…-abc1234`; `dev` for `swift run`).
    /// The app says it at startup.
    package static var writer="dev"

    package final class Prepared {
        package let candidate:Configuration
        package let reset:Bool
        package let source:String
        private let readOnly:Bool
        private let files:ConfigurationFileSystem
        private let folder:any PrivateFolder
        private let parentPath:String
        private let name:String
        private var temporary:String?
        private var backup:String?
        /// The file before the first one that names keys, kept for good as `SchemaV2.backupName`.
        private var keysBackup:String?
        private let original:FileStamp?
        /// CFG-CORE: `local.json` beside the file (the cards), staged with it and checked like it.
        private var localTemporary:String?
        private let localOriginal:FileStamp?
        private var committed=false

        package init(path:String,candidate:Configuration?,reset:Bool,files:ConfigurationFileSystem,readOnly:Bool=false) throws {
            self.reset=reset;self.files=files;self.readOnly=readOnly
            let url=URL(fileURLWithPath:path)
            var parent=url.deletingLastPathComponent().path,filename=url.lastPathComponent
            if readOnly {
                while try Self.io({try Files.facts(parent)}) == nil {
                    let above=Paths.parent(parent)
                    guard above != parent else {throw Failure.io}
                    filename=URL(fileURLWithPath:parent).lastPathComponent
                    parent=above
                }
            }
            parentPath=parent;name=filename
            guard !name.isEmpty,name != ".",name != ".." else {throw Failure.io}
            let folder=try Self.io {try files.folder(parent,create:!readOnly)}
            self.folder=folder
            do {
                let old=try Self.read(folder,name)
                original=old?.0
                let oldLocal=try Self.read(folder,Configuration.localFile)
                localOriginal=oldLocal?.0
                let local=try Configuration.localRoot(oldLocal?.1)
                self.candidate=try candidate ?? old.map {try Configuration.validated($0.1).withLocal(local)} ?? Configuration.shipped.withLocal(local)
                source=(reset || (readOnly && old == nil)) ? "builtIn":"file"
                if !readOnly {
                    _ = try Self.read(folder,name+".bak")
                    if !reset {
                        let data=try self.candidate.encoded(differencesOnly:true,local:false,writtenBy:ConfigurationStore.writer)
                        temporary=try Self.stage(data,in:folder)
                        if let old,SchemaV2.namesKeys(data),!SchemaV2.namesKeys(old.1),try Self.read(folder,SchemaV2.backupName) == nil {
                            keysBackup=try Self.stage(old.1,in:folder)
                        }
                    }
                    if let data=self.candidate.localData(replacing:oldLocal?.1),data != oldLocal?.1 {
                        localTemporary=try Self.stage(data,in:folder)
                    }
                    if let old {backup=try Self.stage(old.1,in:folder)}
                }
            } catch {
                if let localTemporary {_ = folder.remove(localTemporary)}
                if let temporary {_ = folder.remove(temporary)}
                if let backup {_ = folder.remove(backup)}
                if let keysBackup {_ = folder.remove(keysBackup)}
                throw error
            }
        }
        deinit {
            if let keysBackup {_ = folder.remove(keysBackup)}
            if let localTemporary {_ = folder.remove(localTemporary)}
            if let temporary {_ = folder.remove(temporary)}
            if let backup {_ = folder.remove(backup)}
        }
        /// Metadata-only final check, also used before releasing control input.
        package func verify() throws {
            guard !committed else {throw Failure.io}
            let reopened=try Self.io {try files.folder(parentPath,create:false)}
            guard reopened.identity==folder.identity,
                  try Self.stamp(folder,name)==original,
                  try Self.stamp(folder,Configuration.localFile)==localOriginal else {throw Failure.io}
            if !readOnly {_ = try Self.stamp(folder,name+".bak")}
        }
        /// Never yield between this successful return and publishing candidate.
        package func commit() throws {
            try verify()
            if readOnly {committed=true;return}
            // The cards first: if the main file then fails, they are in both files, and reading prefers the main one.
            if let localTemporary {
                guard folder.rename(localTemporary,to:Configuration.localFile) else {throw Failure.io}
                self.localTemporary=nil
            }
            if let backup {
                guard folder.rename(backup,to:name+".bak") else {throw Failure.io}
                self.backup=nil
            }
            if let keysBackup {
                guard folder.rename(keysBackup,to:SchemaV2.backupName) else {throw Failure.io}
                self.keysBackup=nil
            }
            if reset {
                if original != nil {guard folder.remove(name) else {throw Failure.io}}
            } else {
                guard let temporary,folder.rename(temporary,to:name) else {throw Failure.io}
                self.temporary=nil
            }
            committed=true
        }
        /// Every refusal of the file system is one failure to the callers.
        private static func io<T>(_ body:() throws -> T) throws -> T {
            do {return try body()} catch is Files.Failure {throw Failure.io}
        }
        private static func stamp(_ folder:any PrivateFolder,_ name:String) throws -> FileStamp? {
            try io {try folder.stamp(name,most:Configuration.maxBytes)}
        }
        private static func read(_ folder:any PrivateFolder,_ name:String) throws -> (FileStamp,Data)? {
            try io {try folder.read(name,most:Configuration.maxBytes)}
        }
        private static func stage(_ data:Data,in folder:any PrivateFolder) throws -> String {try io {try folder.stage(data)}}
    }
}
