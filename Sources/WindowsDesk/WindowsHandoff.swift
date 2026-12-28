// XP-307: the handoff on Windows. The runtime is DSRuntime's Handoff and where it plugs in is DSApp's (PadSession); here is
// what it needs of this computer: the transport, the pointer and screens, the name and addresses, the USB microphone.
import DSApp
import DSAudio
import DSBase
import DSConfig
import DSRuntime
import Foundation
import PAL
import PlatformWindows

package enum WindowsHandoff {
    /// This computer's side of it.
    static func peer(pointer: PointerOutput, injector: any InputInjector, screens: any Screens, engine: any EngineLoop) -> PeerParts {
        PeerParts(
            link: { WindowsPeerLink($0, engine: engine) },
            name: { ProcessInfo.processInfo.hostName.split(separator: ".").first.map(String.init) ?? "Windows" },
            bounds: {
                let union = screens.all.reduce(CGRect.null) { $0.union($1.frame) }
                return union.isNull ? .zero : union
            },
            warp: { point in try? injector.submit([.warp(to: point)]) }, releaseMouseButtons: { pointer.releaseButtons() },
            addresses: { WindowsPeerLink.addresses() })
    }

    /// The controller's own USB microphone, 48 kHz mono, until cancelled. Finding and opening it takes a moment: not on the engine.
    static func usbMicrophone(_ take: @escaping ([Float]) -> Void) -> Cancellation {
        let queue = DispatchQueue(label: "ds-control.handoff.microphone", qos: .userInitiated)
        nonisolated(unsafe) var open: WindowsMicrophone?       // `queue`'s
        queue.async {
            guard let own = WindowsUSBIPMicrophone.controllerInput() else { print("🎙 另一台电脑的收音未开始：没有找到手柄的有线麦克风"); return }
            let made = WindowsMicrophone(rate: 48_000, device: own.uid) { block in take(block.map { Float($0) / 32768 }) }
            do { try made.start(); open = made } catch { print("🎙 另一台电脑的收音未开始：\(error)") }
        }
        return Cancellation { queue.async { open?.stop(); open = nil } }
    }
}

extension WindowsHandoff {
    private static let firewallRead = Lock(initialState: (at: -Double.infinity, state: WindowsFirewall?.none))
    /// While the handoff is on: whether Windows Firewall lets the other computer in ("ask", "allowed", "blocked"), for
    /// the page to say what to do. Read at most every ten seconds (it walks all the firewall's rules).
    static func firewall(now: Double = AppEngine.clock.now) -> String? {
        guard Handoff.shared.enabled else { return nil }
        return firewallRead.withLock { read in
            if now - read.at > 10 { read = (now, WindowsFirewall.state()) }
            return read.state?.rawValue
        }
    }
}
