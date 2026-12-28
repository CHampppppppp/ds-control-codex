// PICK-EGO wiring: this Mac's side of `AgentPicking` (Sources/DSApp), which joins it to the App for both systems. Only
// wiring; no decisions.
import DSConfig
import Foundation
import PlatformHost

extension PickParts {
    static let thisMac: PickParts = PickParts(
        apps: PickAppParts(
            front: { PickApps.frontmost() }, running: { PickApps.running() },
            activate: { AgentPickService.liveActivateProcess($0, $1, forceLaunchServices: false) },
            activateHarder: .here({ AgentPickService.liveActivateProcess($0, $1, forceLaunchServices: true) }),
            onFront: { PickApps.observeActivation($0) }, onQuit: { PickApps.observeQuit($0) }, owner: { PickApps.windowOwner(at: $0) }),
        input: PickInputParts(
            click: PickInput.liveClick, scroll: PickInput.liveScroll, escape: { PickInput.escape() }, drag: .live,
            chord: { PickInput.chord($0) }, type: { PickInput.type($0) }, paste: { PickInput.paste($0, mode: $1, $2) },
            copy: { PickClipboard.write($0) }, clipboard: { PickClipboard.read() },
            release: { Desktop.agentKeyboard.flush(); Desktop.releaseMouseButtons() },
            held: { PickHeldInputs.live() }, onPerson: { PickPersonInput.watch($0) }),
        source: { PickLive.source() },
        isBrowser: { _ in { WebBrowsers.contains($0) } },
        marks: { let page = MarksPage(in: MacPageWindows(resources: appResources)); return PickMarks(canvas: page, presence: page) },
        speech: { LiveAgentSpeech() },
        scrollSettles: 0.14,
        screen: PickScreenParts(frames: { PlatformHost.screens.all.map(\.frame) }, open: { SessionAvailability.shared.sessionOpenNow() },
                                onLock: { SessionAvailability.shared.onRevoked($0); return SessionAvailability.shared }))
}
