// ds-control-audiod — DS Control's root helper (launchd job com.lunar13737.ds-control.audio, a system daemon in
// /Library/LaunchDaemons that runs a copy in /Library/PrivilegedHelperTools). It never opens the controller: the App
// does all HID. `--install <App>` installs it; `--reinstall <App>` first removes every earlier version's driver.
//
//   - Installs the HAL plug-in bundled in the App into /Library/Audio/Plug-Ins/HAL (coreaudiod restarts once when it
//     changes) and removes the earlier separate experimental kit, whose own daemon would seize the controller.
//   - Owns the shared audio region and relays between the plug-in and the App (HelperState, ds5_shared.h).
//   - Holds the 7.5 ms Bluetooth link rhythm for the App: the Darwin notification state that bluetoothd reads as
//     "console mode" (design 6). Only root may set it; it is always restored, also after a crash.
//   - Keeps AirDrop / Handoff's peer-to-peer radio (awdl0) down while the App drives the other Mac or is driven by
//     it (HANDOFF-RADIO): its channel hops stall the Wi-Fi link. Only what it lowered is raised again, also after a crash.

import AudioHelperCore
import CryptoKit
import Darwin
import notify
import Foundation
import os
import PadAudioShared
@preconcurrency import XPC

let log = Logger(subsystem: "com.lunar13737.ds-control.audio", category: "helper")
let queue = DispatchQueue(label: "com.lunar13737.ds-control.audio")

// MARK: Link rhythm (design 6)

enum LinkRhythm {
    static let name = "com.apple.system.console_mode_changed"
    static let marker = "/var/run/ds-control-audiod.link" // holds the original state while ours is set; gone at reboot
    static var token: Int32 = -1

    static func state() -> UInt64? {
        if token < 0, notify_register_check(name, &token) != NOTIFY_STATUS_OK { return nil }
        var value: UInt64 = 0
        return notify_get_state(token, &value) == NOTIFY_STATUS_OK ? value : nil
    }
    static func set(_ value: UInt64) {
        guard state() != nil else { log.error("link rhythm: notification unavailable"); return }
        notify_set_state(token, value); notify_post(name)
    }
    static func hold(_ fast: Bool) {
        if fast {
            guard !FileManager.default.fileExists(atPath: marker), let original = state() else { return }
            FileManager.default.createFile(atPath: marker, contents: Data(String(original).utf8))
            set(1); log.info("link rhythm 7.5 ms (was \(original))")
        } else { restore() }
    }
    /// Puts back the value found before we set ours, if ours is still recorded (also after a crash).
    static func restore() {
        guard let text = try? String(contentsOfFile: marker, encoding: .utf8) else { return }
        set(UInt64(text.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0)
        try? FileManager.default.removeItem(atPath: marker)
        log.info("link rhythm restored")
    }
}

// MARK: Peer-to-peer radio (HANDOFF-RADIO)

/// AirDrop / Handoff's radio (awdl0) moves the Wi-Fi to its own channel about every half second; while two Macs are
/// linked the App asks for it to stay down (the link to the other Mac: 91 ms average, 594 ms peaks with it up;
/// 11 ms, 22 ms peaks with it down; 2026-11-26). macOS raises it again whenever a feature wants it, so while held a
/// timer lowers it again. The marker says we lowered it (it survives a crash until reboot): restore only raises what
/// we took down.
enum PeerRadio {
    static let interface = "awdl0"
    static let marker = "/var/run/ds-control-audiod.awdl"
    static var timer: DispatchSourceTimer?

    /// nil when this Mac has no such interface.
    static func isUp() -> Bool? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }
        var next = list
        while let entry = next {
            if String(cString: entry.pointee.ifa_name) == interface { return entry.pointee.ifa_flags & UInt32(IFF_UP) != 0 }
            next = entry.pointee.ifa_next
        }
        return nil
    }
    static func hold(_ on: Bool) { if on { pause() } else { restore() } }
    /// Lowers the radio if it is up and remembers that it did.
    private static func lower() {
        guard isUp() == true else { return }
        if !FileManager.default.fileExists(atPath: marker) { FileManager.default.createFile(atPath: marker, contents: Data("1".utf8)) }
        let status = Installation.run("/sbin/ifconfig", [interface, "down"])
        if status == 0 { log.info("peer-to-peer radio paused") } else { log.error("peer-to-peer radio pause failed: \(status)") }
    }
    private static func pause() {
        guard timer == nil else { return }
        lower()
        let watch = DispatchSource.makeTimerSource(queue: queue)
        watch.schedule(deadline: .now() + 1, repeating: 1)
        watch.setEventHandler { lower() }
        watch.resume(); timer = watch
    }
    static func restore() {
        timer?.cancel(); timer = nil
        guard FileManager.default.fileExists(atPath: marker) else { return }
        try? FileManager.default.removeItem(atPath: marker)
        let status = Installation.run("/sbin/ifconfig", [interface, "up"])
        if status == 0 { log.info("peer-to-peer radio restored") } else { log.error("peer-to-peer radio restore failed: \(status)") }
    }
}

// MARK: App and self-install

/// The App this helper serves: `--app <path>` as the system daemon's plist gives it, else the bundle around this
/// executable (an older install that ran from inside the App).
let appBundle: URL = {
    let arguments = CommandLine.arguments
    if let index = arguments.firstIndex(of: "--app"), index + 1 < arguments.count {
        let app = URL(fileURLWithPath: arguments[index + 1])
        // Installed for a path that is gone (a translocated copy, or the App was moved): the usual place still serves.
        if FileManager.default.fileExists(atPath: app.path) { return app }
        return URL(fileURLWithPath: "/Applications/DS Control.app")
    }
    return Bundle.main.bundleURL
}()

enum SelfInstall {
    static let label = "com.lunar13737.ds-control.audio"
    static let plist = "/Library/LaunchDaemons/\(label).plist"
    static let helper = "/Library/PrivilegedHelperTools/com.lunar13737.ds-control.audiod"
    static func bundledHelper(in app: URL) -> URL { app.appendingPathComponent("Contents/MacOS/ds-control-audiod") }

    /// Copies `source` over the installed helper as root:wheel 0755, through a staging file so a running copy keeps
    /// its own. False when it cannot.
    static func copyHelper(from source: URL) -> Bool {
        let files = FileManager.default, staging = helper + ".new"
        try? files.createDirectory(atPath: "/Library/PrivilegedHelperTools", withIntermediateDirectories: true)
        try? files.removeItem(atPath: staging)
        do { try files.copyItem(at: source, to: URL(fileURLWithPath: staging)) } catch { return false }
        guard Installation.run("/usr/sbin/chown", ["root:wheel", staging]) == 0,
              Installation.run("/bin/chmod", ["755", staging]) == 0, rename(staging, helper) == 0 else { return false }
        return true
    }

    /// `ds-control-audiod --install <App>`, run once as root by the App (an administrator's password). Writes the
    /// system daemon and starts it. Exits.
    static func run(app: String) -> Never {
        let appURL = URL(fileURLWithPath: app)
        guard copyHelper(from: bundledHelper(in: appURL)) else { fputs("cannot install the helper\n", stderr); exit(1) }
        let daemon: [String: Any] = [
            "Label": label,
            "ProgramArguments": [helper, "--app", app],
            "MachServices": [label: true],
            "RunAtLoad": true,
        ]
        guard let data = try? PropertyListSerialization.data(fromPropertyList: daemon, format: .xml, options: 0),
              FileManager.default.createFile(atPath: plist, contents: data, attributes: [.posixPermissions: 0o644]),
              Installation.run("/usr/sbin/chown", ["root:wheel", plist]) == 0 else { fputs("cannot write the daemon\n", stderr); exit(1) }
        _ = Installation.launchctl(["bootout", "system/\(label)"])
        guard Installation.launchctl(["bootstrap", "system", plist]) == 0 else { fputs("cannot start the daemon\n", stderr); exit(1) }
        exit(0)
    }

    /// BT-REPAIR, `--reinstall <App>` (the installer on every update, and the App's 去修复): everything an earlier
    /// version left of the Bluetooth driver goes first, whatever certificate signed it: the running daemon, its plist,
    /// the helper and the HAL plug-in. `run` then installs this App's own, and the new helper puts its plug-in in
    /// place at launch. The user's files (configuration, logs, memos) are not the driver's and are never touched.
    /// The plug-in stays when it is already this App's own (same build stamp, signed with this helper's certificate):
    /// removing it made every update restart coreaudiod, and on the maintainer's Mac 2026-11-26 that restart, with
    /// the 重启系统音频 that followed it, left coreaudiod at 100 % CPU answering no app (AUDIO-FREEZE again).
    static func clean(app: URL) {
        _ = Installation.launchctl(["bootout", "system/\(label)"])
        LinkRhythm.restore()   // the old daemon may have been stopped while holding the fast rhythm
        PeerRadio.restore()    // or the peer-to-peer radio pause
        let files = FileManager.default
        let installedPlugin = Installation.halDirectory.appendingPathComponent(Installation.plugin)
        let keepPlugin = Installation.isOwn(installedPlugin, app: app)
        if keepPlugin { log.info("installed plug-in is this App's own; kept (no coreaudiod restart)") }
        for path in [plist, helper, helper + ".new"] + (keepPlugin ? [] : [installedPlugin.path])
        where files.fileExists(atPath: path) {
            do { try files.removeItem(atPath: path) } catch { fputs("cannot remove \(path): \(error.localizedDescription)\n", stderr) }
        }
        _ = Installation.removeLegacyKit()
    }

    /// The App was updated: take its helper when it differs from this one and is signed with this helper's own
    /// certificate. No password; the App's next hello then makes this copy exit so launchd starts the new one.
    static func update() {
        let source = bundledHelper(in: appBundle)
        guard Bundle.main.executablePath == helper, let new = try? Data(contentsOf: source),
              let current = try? Data(contentsOf: URL(fileURLWithPath: helper)), new != current else { return }
        guard Signing.accepts(source, identifier: "com.lunar13737.ds-control.audiod") else {
            log.error("App's helper is not signed with this helper's certificate; kept the installed one"); return
        }
        if copyHelper(from: source) { log.info("helper updated from the App") } else { log.error("helper update failed") }
    }
}

if let index = CommandLine.arguments.firstIndex(of: "--install"), index + 1 < CommandLine.arguments.count {
    SelfInstall.run(app: CommandLine.arguments[index + 1])
}
if let index = CommandLine.arguments.firstIndex(of: "--reinstall"), index + 1 < CommandLine.arguments.count {
    SelfInstall.clean(app: URL(fileURLWithPath: CommandLine.arguments[index + 1]))
    SelfInstall.run(app: CommandLine.arguments[index + 1])
}

// MARK: Installation

enum Installation {
    static let halDirectory = URL(fileURLWithPath: "/Library/Audio/Plug-Ins/HAL")
    static let plugin = "DSControlAudio.driver"

    static func version(_ bundle: URL) -> String? {
        (NSDictionary(contentsOf: bundle.appendingPathComponent("Contents/Info.plist"))?["CFBundleVersion"]) as? String
    }
    /// The installed plug-in is the one `app` carries: same build stamp and signed with this helper's certificate.
    static func isOwn(_ installed: URL, app: URL) -> Bool {
        let bundled = app.appendingPathComponent("Contents/Library/Audio/\(plugin)")
        guard let want = version(bundled), version(installed) == want else { return false }
        return Signing.accepts(installed, identifier: "com.lunar13737.ds-control.audio.driver")
    }

    /// True when coreaudiod has to restart to see the change.
    static func run() -> Bool {
        var changed = removeLegacyKit()
        let bundled = appBundle.appendingPathComponent("Contents/Library/Audio/\(plugin)")
        let installed = halDirectory.appendingPathComponent(plugin)
        guard let want = version(bundled) else { log.error("no bundled plug-in at \(bundled.path, privacy: .public)"); return changed }
        let driverID = "com.lunar13737.ds-control.audio.driver"
        // Same version but another signer (one signed with an Apple certificate before 2026-11-23): replace it too.
        let resign = version(installed) == want && !Signing.accepts(installed, identifier: driverID)
        if version(installed) != want || resign {
            if resign { log.info("installed plug-in has another signer; replacing it") }
            // Loaded into coreaudiod: only one signed with this helper's own certificate.
            guard Signing.accepts(bundled, identifier: driverID) else {
                log.error("bundled plug-in is not signed with this helper's certificate; not installed"); return changed
            }
            let staging = halDirectory.appendingPathComponent(".\(plugin).new")
            do {
                let files = FileManager.default
                try? files.removeItem(at: staging)
                try files.copyItem(at: bundled, to: staging)
                // coreaudiod only loads plug-ins owned by root; a copy out of the App keeps the user's ownership.
                guard run("/usr/sbin/chown", ["-R", "root:wheel", staging.path]) == 0 else { throw CocoaError(.fileWriteNoPermission) }
                if files.fileExists(atPath: installed.path) { _ = try files.replaceItemAt(installed, withItemAt: staging) }
                else { try files.moveItem(at: staging, to: installed) }
                // Replacing keeps the old bundle directory's owner (root:staff seen 2026-11-20); make it like the rest.
                _ = run("/usr/sbin/chown", ["-R", "root:wheel", installed.path])
                log.info("installed plug-in \(want, privacy: .public)")
                changed = true
            } catch { log.error("plug-in install failed: \(error.localizedDescription, privacy: .public)") }
        }
        return changed
    }

    /// The earlier experimental kit (upstream driver + its own root daemon) seizes the controller by itself.
    static func removeLegacyKit() -> Bool {
        let files = FileManager.default
        let plist = "/Library/LaunchDaemons/com.psgrok.DualSenseAudio.helper.plist"
        let paths = [plist, "/Library/Application Support/DualSenseAudio", "/Library/Audio/Plug-Ins/HAL/DualSenseAudio.driver"]
        guard paths.contains(where: files.fileExists) else { return false }
        if files.fileExists(atPath: plist) { _ = launchctl(["bootout", "system/com.psgrok.DualSenseAudio.helper"]) }
        for path in paths { try? files.removeItem(atPath: path) }
        log.info("removed the separate experimental Bluetooth audio kit")
        return true
    }

    /// With SIP on, launchd refuses to kickstart coreaudiod; root may still end it and launchd starts it again
    /// (upstream install.sh does the same).
    static func restartCoreAudio() {
        if launchctl(["kickstart", "-k", "system/com.apple.audio.coreaudiod"]) == 0 { log.info("coreaudiod restarted"); return }
        let killed = run("/usr/bin/killall", ["coreaudiod"])
        if killed == 0 { log.info("coreaudiod restarted (killall)") } else { log.error("coreaudiod restart failed: \(killed)") }
    }

    @discardableResult static func launchctl(_ arguments: [String]) -> Int32 { run("/bin/launchctl", arguments) }

    @discardableResult static func run(_ tool: String, _ arguments: [String]) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool); process.arguments = arguments
        do { try process.run(); process.waitUntilExit(); return process.terminationStatus } catch { return -1 }
    }
}

// MARK: Shared region

let regionSize = ds5_shm_size()
var regionAddress: mach_vm_address_t = 0
guard mach_vm_allocate(mach_task_self_, &regionAddress, mach_vm_size_t(regionSize), VM_FLAGS_ANYWHERE) == KERN_SUCCESS,
      let region = UnsafeMutableRawPointer(bitPattern: UInt(regionAddress)), ds5_shm_format(region, regionSize) else {
    log.fault("cannot allocate the shared audio region"); exit(1)
}

// MARK: Peers

/// Our own executable at launch: an App update replaces it, and the App's next hello makes this copy exit so
/// launchd starts the new one.
let launchedBinary: (Int, Date)? = {
    guard let path = Bundle.main.executablePath, let attributes = try? FileManager.default.attributesOfItem(atPath: path) else { return nil }
    return ((attributes[.systemFileNumber] as? Int) ?? 0, (attributes[.modificationDate] as? Date) ?? .distantPast)
}()
func binaryReplaced() -> Bool {
    guard let launchedBinary, let path = Bundle.main.executablePath,
          let attributes = try? FileManager.default.attributesOfItem(atPath: path) else { return true }
    return (attributes[.systemFileNumber] as? Int) ?? 0 != launchedBinary.0 || (attributes[.modificationDate] as? Date) != launchedBinary.1
}

let build = (NSDictionary(contentsOf: appBundle.appendingPathComponent("Contents/Info.plist"))?["DSControlBuild"] as? String) ?? "dev"
var state = HelperState()
var peers: [Int: xpc_connection_t] = [:]
var nextPeer = 0
let coreaudiod = getpwnam("_coreaudiod")?.pointee.pw_uid

func apply(_ effects: [HelperState.Effect]) {
    for effect in effects {
        switch effect {
        case let .lease(app, mic, speaker):
            send(app, [DS5_XPC_OP: DS5_OP_LEASE, DS5_XPC_MIC: mic, DS5_XPC_SPEAKER: speaker])
            log.info("lease mic=\(mic) speaker=\(speaker)")
        case let .presence(plugin, connected): send(plugin, [DS5_XPC_OP: DS5_OP_PRESENCE, DS5_XPC_CONNECTED: connected])
        case let .link(fast): LinkRhythm.hold(fast)
        case let .quietRadio(on): PeerRadio.hold(on)
        case let .cancel(id): if let peer = peers.removeValue(forKey: id) { xpc_connection_cancel(peer) }
        }
    }
}

func dictionary(_ fields: [String: Any], replyTo request: xpc_object_t? = nil) -> xpc_object_t {
    let message = request.flatMap { xpc_dictionary_create_reply($0) } ?? xpc_dictionary_create(nil, nil, 0)
    for (key, value) in fields {
        switch value {
        case let value as Bool: xpc_dictionary_set_bool(message, key, value)
        case let value as Int: xpc_dictionary_set_int64(message, key, Int64(value))
        case let value as String: xpc_dictionary_set_string(message, key, value)
        case let value as xpc_object_t: xpc_dictionary_set_value(message, key, value)
        default: break
        }
    }
    return message
}

func send(_ id: Int, _ fields: [String: Any]) {
    guard let peer = peers[id] else { return }
    xpc_connection_send_message(peer, dictionary(fields))
}

func reply(_ request: xpc_object_t, on peer: xpc_connection_t, _ fields: [String: Any]) {
    xpc_connection_send_message(peer, dictionary(fields, replyTo: request))
}

/// Not in ds5_shared.h: the plug-in never sends them, and the plug-in's build stamp follows that header.
let restartAudioOp = "restart_audio"
/// HANDOFF-RADIO: `quiet_radio` with `on`, from the App (`AudioHelper.quietRadio`).
let quietRadioOp = "quiet_radio", quietRadioOn = "on"
var lastAudioRestart = -Double.infinity
func handle(_ message: xpc_object_t, from id: Int, plugin: Bool, peer: xpc_connection_t) {
    guard let raw = xpc_dictionary_get_string(message, DS5_XPC_OP) else { return }
    let op = String(cString: raw)
    if op == DS5_OP_HELLO {
        let shm = xpc_shmem_create(region, regionSize)
        if plugin {
            apply(state.pluginHello(id))
            reply(message, on: peer, [DS5_XPC_STATUS: HelperState.ok, DS5_XPC_CONNECTED: state.connected, DS5_XPC_SHM: shm])
        } else {
            apply(state.appHello(id))
            reply(message, on: peer, [DS5_XPC_STATUS: HelperState.ok, DS5_XPC_SHM: shm, DS5_XPC_BUILD: build])
            SelfInstall.update()
            if binaryReplaced() {
                log.info("helper binary updated; exiting so launchd starts the new one")
                queue.asyncAfter(deadline: .now() + 0.2) { LinkRhythm.restore(); PeerRadio.restore(); exit(0) }
            }
        }
        return
    }
    if plugin {
        guard let request = HelperState.Request(rawValue: op) else { reply(message, on: peer, [DS5_XPC_STATUS: HelperState.io]); return }
        let (status, effects) = state.request(request, from: id)
        reply(message, on: peer, [DS5_XPC_STATUS: status])
        apply(effects)
    } else if op == DS5_OP_PRESENCE {
        apply(state.presence(xpc_dictionary_get_bool(message, DS5_XPC_CONNECTED), from: id))
    } else if op == DS5_OP_LINK {
        apply(state.link(fast: xpc_dictionary_get_bool(message, DS5_XPC_FAST), from: id))
    } else if op == DS5_OP_CAPTURE, let text = xpc_dictionary_get_string(message, DS5_XPC_STATE) {
        log.info("capture \(String(cString: text), privacy: .public)")
    } else if op == quietRadioOp {
        apply(state.quietRadio(xpc_dictionary_get_bool(message, quietRadioOn), from: id))
    } else if op == restartAudioOp {
        // The App's「重启系统音频」: coreaudiod stopped answering every app on the Mac (hardware 2026-11-19, stuck
        // for minutes after the plug-in install restarted it). Root can end it; launchd starts it again.
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastAudioRestart >= 60 else { log.info("audio restart asked again within a minute; ignored"); return }
        lastAudioRestart = now
        log.info("audio restart asked by the App")
        Installation.restartCoreAudio()
    }
}

enum Signing {
    /// SHA-1 of this helper's leaf certificate (what `certificate leaf = H"…"` names); nil for an ad-hoc build.
    static let leafHash: String? = {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?, info: CFDictionary?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
              SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let certificates = (info as? [String: Any])?[kSecCodeInfoCertificates as String] as? [SecCertificate],
              let leaf = certificates.first else { return nil }
        return Insecure.SHA1.hash(data: SecCertificateCopyData(leaf) as Data).map { String(format: "%02X", $0) }.joined()
    }()

    /// Code with this identifier, signed with this helper's own certificate (pinned by its hash, so DS Control's
    /// self-signed certificate works; no Apple certificate is needed). Nil for an ad-hoc build: nothing to pin.
    static func requirement(_ identifier: String) -> String? {
        leafHash.map { "identifier \"\(identifier)\" and certificate leaf = H\"\($0)\"" }
    }

    /// Whether the file at `url` is intact and signed like `requirement(identifier)`. An ad-hoc helper accepts
    /// anything (a local test build).
    static func accepts(_ url: URL, identifier: String) -> Bool {
        guard let text = requirement(identifier) else { return true }
        var code: SecStaticCode?, requirement: SecRequirement?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess, let requirement else { return false }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
    }
}

/// Only the App signed with this helper's own certificate may connect.
func appRequirement() -> String? { Signing.requirement("com.lunar13737.ds-control") }
let requirement = appRequirement()

func accept(_ peer: xpc_connection_t) {
    let uid = xpc_connection_get_euid(peer)
    let plugin = uid == 0 || uid == coreaudiod
    if !plugin, let requirement { _ = xpc_connection_set_peer_code_signing_requirement(peer, requirement) }
    nextPeer += 1
    let id = nextPeer
    peers[id] = peer
    xpc_connection_set_target_queue(peer, queue)
    xpc_connection_set_event_handler(peer) { event in
        if xpc_get_type(event) == XPC_TYPE_ERROR {
            guard peers.removeValue(forKey: id) != nil else { return }
            apply(state.gone(id)); return
        }
        if xpc_get_type(event) == XPC_TYPE_DICTIONARY { handle(event, from: id, plugin: plugin, peer: peer) }
    }
    xpc_connection_activate(peer)
}

// MARK: Start

LinkRhythm.restore()
PeerRadio.restore()
// coreaudiod restarts only when the plug-in was really replaced. No second try when the plug-in is slow to say hello:
// a busy coreaudiod is slow, and a restart then made it worse (AUDIO-FREEZE, 2026-11-20: each restart set
// AirPlayXPCHelper re-registering its driver thousands of times a minute until the Mac restarted).
if Installation.run() { Installation.restartCoreAudio() }
for sig in [SIGTERM, SIGINT] {
    signal(sig, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: sig, queue: queue)
    source.setEventHandler { LinkRhythm.restore(); PeerRadio.restore(); exit(0) }
    source.resume()
    _ = Unmanaged.passRetained(source)
}
let listener = xpc_connection_create_mach_service(DS5_HELPER_MACH_SERVICE, queue, UInt64(XPC_CONNECTION_MACH_SERVICE_LISTENER))
xpc_connection_set_event_handler(listener) { event in
    if xpc_get_type(event) == XPC_TYPE_CONNECTION { accept(event) }
    else if event === XPC_ERROR_CONNECTION_INVALID { log.fault("cannot listen (launchd must start this helper)"); exit(1) }
}
xpc_connection_activate(listener)
log.info("started \(build, privacy: .public)")
dispatchMain()
