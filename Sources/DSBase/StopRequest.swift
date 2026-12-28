import Dispatch
import Foundation

/// Being asked to end by the program that started this one: SIGTERM on the Mac. Windows has no such request (a program
/// there is ended with its job), so nothing is ever heard.
package enum StopRequest {
    #if !os(Windows)
    private static let source: DispatchSourceSignal = {
        signal(SIGTERM, SIG_IGN)
        return DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global())
    }()
    #endif
    /// Calls `act` when it comes, instead of ending at once. Once in a program's life.
    package static func heard(_ act: @escaping @Sendable () -> Void) {
        #if !os(Windows)
        source.setEventHandler(handler: act)
        source.resume()
        #endif
    }
}
