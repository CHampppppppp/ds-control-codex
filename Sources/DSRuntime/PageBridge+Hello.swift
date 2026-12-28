// XP-117 (design.md §6.2): the page's first request.
import DSConfig
import Foundation

extension PageBridge {
    /// `reported`: what this system's app can do beyond what the key table says.
    package static func helloCommands(reported: [String: Bool]) -> [String: Command] {
        /// `contract`: the one the page was built for (it reads the host's from the answer).
        ["hello": .init([], optional: ["contract"]) { request in
            request.finish(true, BridgeContract.hello(reported: reported))
        }]
    }
}
