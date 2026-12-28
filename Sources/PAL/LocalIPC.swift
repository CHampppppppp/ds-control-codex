// LocalIPC (XP-114, design.md §3.6): the listening end of the local channel between the App and its own tools
// (dsctl, the browser's native messaging host). The connecting end is LocalSocketClient (LocalSocket.swift). An address
// is the path the tools already name (ToolWire.socketPath(), WebWire.socketPath()): on macOS it is the Unix socket's
// path, on Windows the platform makes a named pipe's name from it. Only the user who listens may connect.
import Foundation

public protocol LocalListener: AnyObject {
    /// The next connection, waiting for one; nil once the listener is closed.
    func accept() -> LocalConnection?
    /// Stops listening. An `accept` waiting in another thread returns nil.
    func close()
    /// Told, on the accepting thread, of a caller of another user that was turned away, by its process. A system that lets
    /// no one else open the channel never calls it.
    var refused: ((Int32?) -> Void)? { get set }
}
extension LocalListener {
    public var refused: ((Int32?) -> Void)? { get { nil } set {} }
}

/// Another program listens at that address.
public struct LocalAddressTaken: Error { public init() {} }

public protocol LocalSocketServer: Sendable {
    /// Listens at `address`. Each read and write on an accepted connection waits at most `seconds` (0: no limit).
    /// Throws `LocalAddressTaken` when another process already listens there.
    func listen(_ address: String, seconds: Int) throws -> LocalListener
}
