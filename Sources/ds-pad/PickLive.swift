// PICK-PAD (design §2.3): this Mac's side of picking in any app — the AX thread and the real input behind it.
import AppKit
import DSConfig

/// The live pieces: the AX thread and what it needs.
enum PickLive {
    /// Supervisor change 3: one slow app must not hold the AX thread for the system's 6 s default. Set once, on the
    /// system-wide element (which sets the default for every element of this process), when the AX thread starts.
    static let messagingTimeout: Float = 0.2
    static func prepareThread<T: AXTransport>(_ transport: T) { transport.setDefaultTimeout(messagingTimeout) }

    static func source() -> AXSource<LiveAX> {
        let ax = LiveAX()
        let thread = AXThread(start: { prepareThread(ax) })
        let source = AXSource(transport: ax, executor: thread)
        source.timing.axWriteSettlePoll = 0.04
        source.timing.axWriteSettleWait = 0.16
        source.timing.inputVerifyPoll = 0.04
        source.timing.inputVerifyDelay = 0.20
        source.chromium = { isChromium($0) }
        source.appIdentity = { PickApps.identity(pid: $0) }
        source.click = { point, right in AppEngine.loop.post { PickInput.click(at: point, right: right) } }
        source.clickAsync = { point, right, done in
            AppEngine.loop.post {
                PickInput.click(at: point, right: right)
                thread.async(done)
            }
        }
        source.enterText = { text, mode, collapse in
            AppEngine.loop.post { PickInput.enterText(text, mode: mode, collapseSelection: collapse) }
        }
        source.enterTextAsync = { text, mode, collapse, done in
            AppEngine.loop.post {
                PickInput.enterText(text, mode: mode, collapseSelection: collapse)
                thread.async(done)
            }
        }
        return source
    }

    /// Electron or Chromium: an `Electron Framework`, `Chromium Embedded Framework`, or any framework / helper bundle
    /// carrying a `*(GPU).app`, `*(Renderer).app`, or `chrome_crashpad_handler` (Chrome, Edge, Lark, Codex / ChatGPT…).
    /// Only these get `AXManualAccessibility` / `AXEnhancedUserInterface`.
    static func isChromium(_ pid: pid_t) -> Bool {
        guard let url = NSRunningApplication(processIdentifier: pid)?.bundleURL else { return false }
        return isChromium(bundle: url)
    }
    static func isChromium(bundle url: URL) -> Bool {
        let files = FileManager.default
        let frameworks = url.appendingPathComponent("Contents/Frameworks")
        guard let names = try? files.contentsOfDirectory(atPath: frameworks.path) else { return false }
        if names.contains("Electron Framework.framework") || names.contains("Chromium Embedded Framework.framework") {
            return true
        }
        func hasChromiumHelper(_ entries: [String]) -> Bool {
            entries.contains { entry in
                entry == "chrome_crashpad_handler"
                    || entry.hasSuffix("(GPU).app")
                    || entry.hasSuffix("(Renderer).app")
            }
        }
        if hasChromiumHelper(names) { return true }
        return names.contains { name in
            guard name.hasSuffix(".framework") else { return false }
            let fw = frameworks.appendingPathComponent(name)
            for rel in ["Versions/Current/Helpers", "Helpers"] {
                let entries = (try? files.contentsOfDirectory(atPath: fw.appendingPathComponent(rel).path)) ?? []
                if hasChromiumHelper(entries) { return true }
            }
            return false
        }
    }
}
