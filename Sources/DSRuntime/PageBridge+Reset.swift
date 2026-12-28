import DSConfig
import Foundation

/// AC-SAFE: 恢复默认 (chosen blocks), 恢复出厂设置 and the configuration's status, for the page.
///
/// `factoryReset` only asks for the confirmation and answers `{started}` at once (the bridge gives a message 10 s, the
/// confirmation waits up to 30); the page polls `factoryResetState` and `physicalConfirmState`. Nothing here can say yes.
extension PageBridge {
    private static var factoryResets: [ObjectIdentifier: FactoryReset] = [:]
    /// One per configuration store (as `setupImporter`).
    package var factoryReset: FactoryReset {
        let key = ObjectIdentifier(store)
        if let found = Self.factoryResets[key] { return found }
        let made = FactoryReset(environment: .live(store: store, runtime: runtime) { [weak self] in self?.setupImporter })
        Self.factoryResets[key] = made
        return made
    }

    package static let resetCommands: [String: Command] = [
        "factoryReset": .init([]) { request in request.finish(true, ["started": request.bridge.factoryReset.start()]) },
        "factoryResetState": .init([]) { request in request.finish(true, request.bridge.factoryReset.state) },
    ]
}
