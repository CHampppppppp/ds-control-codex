import AppKit
import Darwin

extension RunMarker {
    private static var crashFD:Int32 = -1
    private static let fatalSignals=[SIGABRT,SIGSEGV,SIGBUS,SIGILL,SIGTRAP,SIGFPE]

    /// The handler only uses a pre-opened descriptor and `write`, then re-raises with the default action.
    static func armCrashHandler(in directory:URL) {
        crashFD=open(directory.appendingPathComponent(fileName).path,O_WRONLY|O_APPEND|O_CLOEXEC)
        guard crashFD>=0 else {return}
        for number in fatalSignals {
            signal(number) { number in
                var line:(UInt8,UInt8,UInt8,UInt8,UInt8,UInt8,UInt8,UInt8,UInt8,UInt8) =
                    (115,105,103,110,97,108,32,48+UInt8(number/10),48+UInt8(number%10),10) // "signal NN\n"
                _=withUnsafeBytes(of:&line) {write(RunMarker.crashFD,$0.baseAddress,$0.count)}
                signal(number,SIG_DFL);raise(number)
            }
        }
    }
}

extension Diagnostics {
    static func collect(logs:URL) -> String {
        let info=Bundle.main.infoDictionary ?? [:]
        let version=L10n.t("app.diagnostics.version.name", ["version": info["CFBundleShortVersionString"] as? String ?? L10n.t("app.diagnostics.version.development.name"), "build": info["CFBundleVersion"] as? String ?? "-"])
        var machine=utsname();uname(&machine)
        let arch=withUnsafeBytes(of:&machine.machine) {String(decoding:$0.prefix {$0 != 0},as:UTF8.self)}
        let system="macOS \(ProcessInfo.processInfo.operatingSystemVersionString) \(arch)"
        let reports=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/DiagnosticReports")
        func modified(_ url:URL) -> Date {((try? url.resourceValues(forKeys:[.contentModificationDateKey]))?.contentModificationDate) ?? .distantPast}
        let crash=(try? FileManager.default.contentsOfDirectory(at:reports,includingPropertiesForKeys:[.contentModificationDateKey]))?
            .filter {$0.lastPathComponent.hasPrefix("DS Control")}.max {modified($0) < modified($1)}
        return collect(logs:logs,version:version,system:system,crash:crash)
    }
}
