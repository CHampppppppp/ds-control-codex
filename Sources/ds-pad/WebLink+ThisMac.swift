// TSK-VIMIUM: the browser link on this Mac — the socket, the app a native messaging host belongs to, and where Chrome
// looks for the host's manifest.
import AppKit
import Darwin
import Foundation
import PlatformMac
import WebWire

extension WebLink {
    convenience init(path: String = WebWire.socketPath(), timeout: Double = 1.5, resolveApp: @escaping (pid_t) -> pid_t? = WebLink.owningApp) {
        self.init(path: path, timeout: timeout, server: MacLocalSocketServer(), resolveApp: resolveApp)
    }

    /// Walks up from `pid` to the first process that is a running app (the browser that started the host).
    static func owningApp(of pid: pid_t) -> pid_t? {
        var current = pid
        for _ in 0..<8 where current > 1 {
            if NSRunningApplication(processIdentifier: current)?.bundleIdentifier != nil { return current }
            guard let parent = parent(of: current), parent != current else { return nil }
            current = parent
        }
        return nil
    }
    static func parent(of pid: pid_t) -> pid_t? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.size
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&name, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info.kp_eproc.e_ppid
    }

    /// Writes the host manifest for every installed Chrome-family browser (its support folder exists); a file that
    /// already says the same is left alone. Returns the files written.
    @discardableResult static func installManifests(hostPath: String, support: String = NSHomeDirectory() + "/Library/Application Support") throws -> [String] {
        let data = manifest(hostPath: hostPath)
        var written: [String] = []
        for browser in browsers {
            let root = support + "/" + browser.folder
            guard FileManager.default.fileExists(atPath: root) else { continue }
            let folder = root + "/NativeMessagingHosts", file = folder + "/\(hostName).json"
            if FileManager.default.contents(atPath: file) == data { continue }
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            try data.write(to: URL(fileURLWithPath: file), options: .atomic)
            written.append(file)
        }
        return written
    }
}
