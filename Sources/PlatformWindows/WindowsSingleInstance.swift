// One DS Control for one signed-in user (XP-202): the first holds a named mutex, which the system lets go of when the
// process ends, however it ends. A later one asks the first to show itself, and quits.
import Foundation
import WinSDK

public final class WindowsSingleInstance: @unchecked Sendable {
    private let mutex: HANDLE

    /// nil when another process of this session has it. Hold it for as long as the program runs.
    public init?(name: String = "DSControl.Instance") {
        // "Local\": of this sign-in session. Existing is enough; nobody waits on it, so nobody needs to own it.
        guard let mutex = CreateMutexW(nil, false, wide("Local\\" + name)) else { return nil }
        if GetLastError() == DWORD(ERROR_ALREADY_EXISTS) { CloseHandle(mutex); return nil }
        self.mutex = mutex
    }
    deinit { CloseHandle(mutex) }

    /// Asks the DS Control that is running to open its window. It may only just have started, so its window is looked
    /// for during `seconds`. False when there was none.
    public static func askRunningToOpen(within seconds: Double = 3) -> Bool {
        let name = wide(WindowsInterface.windowClass), end = GetTickCount64() + ULONGLONG(seconds * 1000)
        repeat {
            if let window = FindWindowW(name, name) {
                // This process was just started by the person, so it may hand on the right to come to the front.
                var process: DWORD = 0
                GetWindowThreadProcessId(window, &process)
                AllowSetForegroundWindow(process)
                return PostMessageW(window, WindowsInterface.openMessage, 0, 0)
            }
            Sleep(50)
        } while GetTickCount64() < end
        return false
    }
}
