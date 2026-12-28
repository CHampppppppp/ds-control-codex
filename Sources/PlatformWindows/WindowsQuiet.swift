// A console tool of which only the exit code matters (usbip.exe), without its console window (`WindowsChild`).
import Foundation

public enum WindowsQuiet {
    /// `done` gets the exit code on a thread of its own; -1 when it did not start. What it prints goes nowhere.
    public static func run(_ program: String, _ arguments: [String], done: @escaping (Int32) -> Void) {
        guard let child = try? WindowsChild.start(program, arguments) else { return done(-1) }
        nonisolated(unsafe) let done = done
        Thread { done(child.wait()) }.start()
    }
}
