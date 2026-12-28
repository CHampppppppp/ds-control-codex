import AppKit
import Darwin

/// What this Mac knows about a running app, for `HandBack` (DSRuntime).
extension HandBack {
    static func describe(_ running: NSRunningApplication?) -> App? {
        guard let running else { return nil }
        let bundle=running.bundleURL.flatMap(Bundle.init(url:))
        return App(bundleID:running.bundleIdentifier,
                   category:bundle?.infoDictionary?["LSApplicationCategoryType"] as? String,
                   executable:running.executableURL?.path ?? path(of:running.processIdentifier))
    }
    private static func path(of pid: pid_t) -> String? {
        var buffer=[CChar](repeating:0,count:Int(MAXPATHLEN)*4)
        guard proc_pidpath(pid,&buffer,UInt32(buffer.count)) > 0 else { return nil }
        return String(cString:buffer)
    }
}
