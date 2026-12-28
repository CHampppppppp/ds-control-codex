// LocalSocketClient (XP-103): the client end of the local socket between dsctl and the App (design.md §1: dsctl uses
// the LocalIPC of its system's platform module). The App's end, and the rest of LocalIPC, come with the task that
// moves the App's side.
import Foundation

public enum LocalRead: Equatable, Sendable {
    /// Bytes that arrived.
    case bytes(Data)
    /// The other end closed, or the read failed.
    case ended
    /// Nothing arrived within the connection's time limit.
    case timedOut
}

public protocol LocalConnection: AnyObject {
    /// Writes all of `data`; false once a write fails or times out.
    func write(_ data: Data) -> Bool
    /// The next bytes, at most `most`.
    func read(most: Int) -> LocalRead
    func close()
    /// The process at the other end; nil when the system does not say.
    var peerProcess: Int32? { get }
}
extension LocalConnection {
    public var peerProcess: Int32? { nil }
}

public protocol LocalSocketClient: Sendable {
    /// A connection to the socket at `path`, nil when nobody listens there. Each read and write waits at most
    /// `seconds`.
    func connect(_ path: String, seconds: Int) -> LocalConnection?
    /// Whether the system keeps this process from the socket at `path` (an Agent's sandbox): that nobody answers then does
    /// not mean that nobody listens.
    func isKept(from path: String) -> Bool
}
