// What the program prints, for its log, and what a crash leaves behind (XP-208).
import CWinShim
import Foundation

public enum WindowsOutput {
    nonisolated(unsafe) private static var sink: (Data) -> Void = { _ in }

    /// Everything printed from now on goes to `sink`, in pieces, on one thread of its own. False: it could not be arranged.
    public static func take(_ sink: @escaping @Sendable (Data) -> Void) -> Bool {
        Self.sink = sink
        return ds5_take_output({ _, bytes, count in if let bytes { WindowsOutput.sink(Data(bytes: bytes, count: Int(count))) } }, nil) == 0
    }
    /// A crash adds a line to this file, which is there already.
    @discardableResult public static func noteCrash(in file: URL) -> Bool { ds5_crash_note(wide(file.path.replacingOccurrences(of: "/", with: "\\"))) == 0 }
}
