import DSConfig
import Foundation

/// CFG-CORE: the page's commands. Each domain lists its own (name, required fields, optional fields, and its handler);
/// the bridge checks every message against the merged table it is given.
extension PageBridge {
    package struct Command {
        package var required: Set<String>
        package var optional: Set<String> = []
        /// nil: handled by the bridge's own switch (the commands that were there before the tables).
        package var handle: ((Request) -> Void)?
        package init(_ required: Set<String>, optional: Set<String> = [], handle: ((Request) -> Void)? = nil) {
            self.required = required; self.optional = optional; self.handle = handle
        }
    }
    /// One message being answered.
    package struct Request {
        package let bridge: PageBridge
        /// The app's own bridge, for the commands that need this system.
        package let host: AnyObject?
        package let payload: [String: Any]
        package let finish: (Bool, [String: Any]) -> Void
        package func fail(_ code: String, _ message: String) { finish(false, PageBridge.error(code, message)) }
    }

    /// The configuration itself (read, validate, apply, reset), recording keys and running macros.
    package static let configurationCommands: [String: Command] = [
        "getSnapshot": .init([]), "getConfig": .init([]),
        "validateConfig": .init(["config"]), "applyConfig": .init(["expectedRevision", "config"]),
        "refreshConnection": .init([]), 
        "startRecording": .init([], optional: ["kind"]), "cancelRecording": .init([]), "enableDesktop": .init([]), "testMacro": .init(["macro"]),
    ]

    /// Writes a change to Global through the store (atomic, published like a page apply), then answers.
    package func writeSettings(_ request: Request, _ change: (inout Configuration) -> Void, answer: @escaping () -> [String: Any]) {
        var next = store.current
        change(&next)
        guard next != store.current else { request.finish(true, answer()); return }
        guard let data = try? next.encoded() else { request.fail("INTERNAL_ERROR", L10n.t("app.bridge.settings.encode.error")); return }
        store.apply(data, expectedRevision: store.revision, runtime: runtime) { result in
            switch result {
            case .success: request.finish(true, answer())
            case .failure(let error): request.finish(false, PageBridge.failure(error))
            }
        }
    }
}
