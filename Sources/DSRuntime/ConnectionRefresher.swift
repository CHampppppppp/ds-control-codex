import DSConfig
import Foundation

package final class ConnectionRefresher {
    package enum State:String {case idle,preparingConfig,suspending,rebuilding,settling,cleanupPending,stoppedFault}
    package private(set) var state=State.idle
    package private(set) var lastRefresh:[String:Any]?
    private let runtime:ConnectionRuntime
    private let store:ConfigurationStore
    private let tasks:ConnectionTasks
    private var running=false,operationGeneration=0
    private var stopped=false
    /// AC-SAFE: `config.json` changed from outside the App is read again while the connection runs (the App's
    /// refresher only: a test's refresher leaves its folder alone).
    private let watcher:ConfigWatcher?
    package var record:(AppLogEvent)->Void = {_ in}
    package init(runtime:ConnectionRuntime,store:ConfigurationStore,scheduler:ConnectionScheduler = .live,watcher:ConfigWatcher?=nil) {
        self.runtime=runtime;self.store=store;tasks=ConnectionTasks(scheduler)
        self.watcher=watcher
    }
    package var refreshing:Bool {![State.idle,.cleanupPending,.stoppedFault].contains(state)}
    private var healAttempts=0
    package func start() {
        guard !stopped,!running else {return}
        running=true;runtime.start();watcher?.start()
        tasks.add(3,repeating:3) { [weak self] in self?.healAmbiguity() }
    }
    /// A lingering "several devices" verdict is refreshed without waiting for the user, at most
    /// three times per episode so a genuine second controller is not rebuilt forever.
    private func healAmbiguity() {
        guard !stopped,state == .idle else {return}
        guard runtime.connectionState=="ambiguous" else {healAttempts=0;return}
        guard healAttempts<3 else {return}
        healAttempts += 1
        refresh { _ in }
    }
    package func refresh(_ completion:@escaping (Result<[String:Any],Error>)->Void) {
        precondition(AppEngine.loop.isOnEngine)
        guard !stopped,!runtime.isStopped else {completion(.failure(ConfigurationStore.Failure.unavailable));return}
        do {try store.beginRefresh()} catch {completion(.failure(error));return}
        record(.refreshStarted)
        state = .preparingConfig;operationGeneration += 1
        let generation=operationGeneration
        store.readForRefresh { [weak self] preparation in
            guard let self,!self.stopped,self.operationGeneration==generation else {
                completion(.failure(ConfigurationStore.Failure.unavailable));return
            }
            self.rebuild(preparation,generation:generation,completion:completion)
        }
    }
    private func rebuild(_ preparation:Result<ConfigurationStore.Prepared,Error>,generation:Int,
                         completion:@escaping (Result<[String:Any],Error>)->Void) {
        var configError:Error?,configurationOutcome="retained"
        var prepared:ConfigurationStore.Prepared?
        do {prepared=try preparation.get();try prepared?.verify()} catch {prepared=nil;configError=error;store.rejectedReload(error)}
        let publication=prepared.map {runtime.configurationPublication($0.candidate)}
        state = .suspending;store.refreshReleasing()
        let released=runtime.pauseConfiguration()
        runtime.discardDiscovery()
        guard released else {
            state = .cleanupPending;store.endRefresh(cleanupPending:true)
            runtime.onConfigurationCleanup={ [weak self] in
                guard let self,!self.stopped else {return}
                self.state = .idle;self.store.endRefresh();self.runtime.resumeConfiguration()
            }
            completion(.success(result(outcome:"failed",configuration:"retained",configError:configError ?? ConfigurationStore.Failure.releasePending,
                                       connectionError:ConfigurationStore.Failure.releasePending)))
            return
        }
        if let prepared,let publication {
            do {try store.publishReload(prepared,publish:publication);configurationOutcome="reloaded"}
            catch {configError=error;store.rejectedReload(error)}
        }
        state = .rebuilding
        runtime.rebuildHIDDiscovery();runtime.resumeConfiguration()
        state = .settling
        let retainedConfigError=configError,retainedOutcome=configurationOutcome
        tasks.add(2) { [weak self] in
            guard let self,!self.stopped,self.operationGeneration==generation else {return}
            let status=self.runtime.connectionState
            let failed=status=="faulted"
            if failed {
                _ = self.runtime.pauseConfiguration();self.runtime.discardDiscovery()
                self.state=self.runtime.cleanupPending ? .cleanupPending:.stoppedFault
                if self.runtime.cleanupPending {
                    self.runtime.onConfigurationCleanup={ [weak self] in
                        guard let self,!self.stopped else {return}
                        self.store.endRefresh();self.runtime.resumeConfiguration();self.state = .stoppedFault
                    }
                }
            } else {self.state = .idle}
            self.store.endRefresh(cleanupPending:self.runtime.cleanupPending)
            completion(.success(self.result(outcome:failed ? "failed":status,configuration:retainedOutcome,configError:retainedConfigError,
                                            connectionError:failed ? ConfigurationStore.Failure.io:nil)))
        }
    }
    private func result(outcome:String,configuration:String,configError:Error?,connectionError:Error?) -> [String:Any] {
        func error(_ value:Error?) -> Any {
            guard let value else {return NSNull()}
            return ["code":(value as? ConfigurationStore.Failure)?.rawValue ?? "INVALID_CONFIG",
                    "message":value is ConfigurationStore.Failure ? L10n.t("app.connectionRefresher.unfinished.status"):L10n.t("app.connectionRefresher.rejected.status"),
                    "fields":Configuration.fieldErrors(value)] as [String:Any]
        }
        let result:[String:Any] = ["connection":["outcome":outcome,"hidCount":runtime.hidCount,"error":error(connectionError)],
                                  "configuration":["outcome":configuration,"revision":store.revision.object,"error":error(configError)],
                                  "finishedAt":ISO8601DateFormatter().string(from:AppEngine.clock.wallNow),"cleanupPending":runtime.cleanupPending]
        lastRefresh=result
        if configError != nil {record(.configRejected)} else if configuration=="reloaded" {record(.configApplied)}
        record(connectionError==nil ? .refreshCompleted:.refreshFailed)
        return result
    }
    package func stop() {
        stopped=true;operationGeneration += 1;tasks.cancel();watcher?.stop();store.stop()
    }
    deinit {tasks.cancel()}
}
