// A page over each screen, all drawn by the first one (`PageGroup`, PAL): it opens the others with window.open, and a view that
// has gone nowhere yet is handed to it; WebView2 then keeps them all in the process of the page that asked. One window over each
// screen, not one for each part: every view costs graphics memory of its own.
import CWinShim
import Foundation
import WinSDK

public final class WindowsOverlayGroup: @unchecked Sendable {
    public struct Events {
        /// On the interface thread, all of them.
        var message: ([String: Any]) -> Void, loaded: () -> Void, ended: () -> Void
        public init(message: @escaping ([String: Any]) -> Void, loaded: @escaping () -> Void, ended: @escaping () -> Void) {
            self.message = message; self.loaded = loaded; self.ended = ended
        }
    }
    private let environment: WindowsWebEnvironment, url: String, part: String, resource: (URL) -> WindowsWebAnswer?, events: Events
    // Interface thread only.
    private var overlays: [WindowsOverlay] = [], missing: Set<Int> = [], load = 0

    /// `part`: what the pages after the first are, each with `#` and its screen's number.
    public init(environment: WindowsWebEnvironment, url: String, part: String, resource: @escaping (URL) -> WindowsWebAnswer?, events: Events) {
        self.environment = environment; self.url = url; self.part = part; self.resource = resource; self.events = events
    }
    /// A window for `load`: its own, empty and not shown.
    public func overlay(first: Bool) -> WindowsOverlay {
        WindowsOverlay(environment: environment, url: first ? url : part, size: CGSize(width: 16, height: 16), resource: resource, loaded: {})
    }
    /// `begin` is what the first page is asked once it says `{type: 'ready'}`: it opens a page for each of the other windows, and says
    /// `{type: 'part', name}` for each window it can draw in, its own too.
    public func load(_ scripts: [String], _ overlays: [WindowsOverlay], begin: String) {
        environment.interface.post { [self] in
            end()
            self.overlays = overlays; missing = Set(overlays.indices); load += 1
            let load = load, there = { [weak self] (index: Int) in
                guard let self, load == self.load, missing.remove(index) != nil, missing.isEmpty else { return }
                events.loaded()
            }
            overlays.first?.hold(.url(url), scripts: scripts, terminated: { [weak self] in self?.gone(load) }, message: { [weak self] said in
                guard let self, load == self.load else { return }
                switch said["type"] as? String {
                case "ready": self.overlays.first?.run(begin)
                case "part": if let index = (said["name"] as? String).flatMap(Int.init) { there(index) }
                default: events.message(said)
                }
            }, opening: { [weak self] asked, opening in
                guard let self, load == self.load, let index = asked.fragment.flatMap(Int.init), index > 0, index < self.overlays.count, asked.absoluteString == "\(part)#\(index)" else { opening.refuse(); return }
                self.overlays[index].hold(.opening(opening), scripts: scripts, terminated: { [weak self] in self?.gone(load) })
            })
        }
    }
    public func unload() { environment.interface.post { [self] in end() } }
    /// Their process went: each view says so, once is enough.
    private func gone(_ which: Int) {
        // Not inside the view's own callback.
        environment.interface.post { [self] in
            guard which == load else { return }
            end()
            events.ended()
        }
    }
    private func end() {
        load += 1
        for overlay in overlays.reversed() { overlay.empty() }
    }
}
