// TSK-VIMIUM: the Chrome native messaging host. Chrome starts it for the extension (browser-extension/
// background_scripts/ds_bridge.js); it connects to DS Control's local socket and forwards whole frames both ways.
// While DS Control is not running it retries every second, and tells the extension when the app comes and goes.
// It exits when Chrome closes its stdin.
//
// XP-114: portable. The socket is the platform's local channel (PlatformHost.localSocket: a Unix socket on macOS, a
// named pipe on Windows), standard input and output are read and written as bytes (on Windows they are switched out of
// text mode first, or a 0x0A in a frame's length would gain a 0x0D), and the browser's process id comes from the
// platform. What it sends and when is as before.
import DSBase
import Foundation
import PAL
import PlatformHost
import WebWire

PlatformHost.ignoreBrokenPipes()
PlatformHost.binaryStandardIO()

let lock = NSLock()
var appConnection: LocalConnection?
let toBrowserLock = NSLock()

func toBrowser(frame: Data) {
    toBrowserLock.lock(); defer { toBrowserLock.unlock() }
    do { try FileHandle.standardOutput.write(contentsOf: frame) } catch { exit(0) }
}
func toBrowser(_ object: [String: Any]) {
    guard let frame = try? WebWire.frame(object) else { return }
    toBrowser(frame: frame)
}
func toBrowser(payload: Data) {
    guard let frame = try? WebWire.frame(payload) else { return }
    toBrowser(frame: frame)
}

let path = WebWire.socketPath()
/// A read or write to the app waits at most this long; a quiet app is waited for again (`timedOut`).
let waitSeconds = 5

// Browser → app. Frames that arrive while the app is away are dropped; the extension resends its hello on
// `host.connected`, and every request it made in between has already failed on `host.disconnected`.
Thread.detachNewThread {
    var decoder = WebWire.Decoder()
    while true {
        let chunk = FileHandle.standardInput.availableData
        if chunk.isEmpty { exit(0) }
        guard let payloads = try? decoder.append(chunk) else { exit(1) }
        for payload in payloads {
            guard let frame = try? WebWire.frame(payload) else { continue }
            lock.lock(); let connection = appConnection; lock.unlock()
            _ = connection?.write(frame)
        }
    }
}

// App → browser, reconnecting forever.
var announcedAway = false
while true {
    guard let connection = PlatformHost.localSocket.connect(path, seconds: waitSeconds) else {
        if !announcedAway { toBrowser(["type": "host.disconnected"]); announcedAway = true }
        Thread.sleep(forTimeInterval: 1)
        continue
    }
    var hello: [String: Any] = ["type": "host.hello", "v": WebWire.version]
    if let browser = PlatformHost.parentProcessID() { hello["browserPid"] = Int(browser) }
    guard let helloFrame = try? WebWire.frame(hello), connection.write(helloFrame) else {
        connection.close(); Thread.sleep(forTimeInterval: 1); continue
    }
    lock.lock(); appConnection = connection; lock.unlock()
    announcedAway = false
    toBrowser(["type": "host.connected"])
    var decoder = WebWire.Decoder()
    reading: while true {
        switch connection.read(most: 65536) {
        case .timedOut: continue reading
        case .ended: break reading
        case .bytes(let bytes):
            guard let payloads = try? decoder.append(bytes) else { break reading }
            for payload in payloads { toBrowser(payload: payload) }
        }
    }
    lock.lock(); appConnection = nil; lock.unlock()
    connection.close()
    toBrowser(["type": "host.disconnected"])
    announcedAway = true
    Thread.sleep(forTimeInterval: 1)
}
