// A program run in the background without a window, together with everything it starts: ending it ends them all, and
// so does the end of this program.
import DSBase
import Foundation
import PAL
import WinSDK

public final class WindowsJob: @unchecked Sendable {
    public struct Failure: Error, CustomStringConvertible { public let description: String }
    private let job: HANDLE
    private init(_ job: HANDLE) { self.job = job }
    deinit { CloseHandle(job) }

    /// Ends it at once; `exit` is still told.
    public func end() { TerminateJobObject(job, 1) }

    /// With no input and its output in `log`. `exit` gets its exit code on the engine.
    public static func start(_ program: String, _ arguments: [String], environment: [String: String], directory: String, log: String,
                             engine: any EngineLoop, exit: @escaping (Int32) -> Void) throws -> WindowsJob {
        func failed(_ what: String) -> Failure { Failure(description: what + " \(GetLastError())") }
        guard let handle = CreateJobObjectW(nil, nil) else { throw failed("CreateJobObject") }
        let job = WindowsJob(handle)
        var limits = JOBOBJECT_EXTENDED_LIMIT_INFORMATION()
        limits.BasicLimitInformation.LimitFlags = DWORD(JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE)
        guard SetInformationJobObject(handle, JobObjectExtendedLimitInformation, &limits, DWORD(MemoryLayout.size(ofValue: limits))) else { throw failed("SetInformationJobObject") }

        guard let output = WindowsChild.file(WindowsChild.windows(log), DWORD(GENERIC_WRITE), DWORD(CREATE_ALWAYS)) else { throw failed("CreateFile") }
        defer { CloseHandle(output) }
        guard let input = WindowsChild.file("NUL", DWORD(GENERIC_READ), DWORD(OPEN_EXISTING)) else { throw failed("CreateFile") }
        defer { CloseHandle(input) }
        // In the job before its first instruction, so nothing it starts is outside.
        let child = try WindowsChild.start(program, arguments, environment: environment, directory: directory, input: input, output: output, errors: output) {
            guard AssignProcessToJobObject(handle, $0) else { throw failed("AssignProcessToJobObject") }
        }
        nonisolated(unsafe) let exit = exit
        let waiting = Thread {
            // The job ends with the last one who holds it: that is not before the program is done.
            let code = withExtendedLifetime(job) { child.wait() }
            engine.post { exit(code) }
        }
        waiting.name = "ds-control.job"
        waiting.start()
        return job
    }
}
