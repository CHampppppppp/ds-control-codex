import DSBase
import DSConfig
import DSRuntime
import Foundation
import PAL

/// `dsctl keyboard open|close|type`: the socket handler forwards to the service on the engine.
extension StoreToolHost: CLIPadKeyboardService {
    package func keyboardOpen(_ done: @escaping (CLIPadKeyboardState) -> Void) {
        AppEngine.loop.onEngine {
            let service = PadKeyboardService.shared, wasOpen = service.coordinator().padKeyboard.isOpen
            let refused = service.open()
            // The panel places itself as it shows; the reply waits for that.
            AppEngine.loop.post { done(service.state(wasOpen: wasOpen, refused: refused)) }
        }
    }
    package func keyboardClose(_ done: @escaping (CLIPadKeyboardState) -> Void) {
        AppEngine.loop.onEngine {
            let service = PadKeyboardService.shared
            let wasOpen = service.close()
            done(service.state(wasOpen: wasOpen))
        }
    }
    package func keyboardLang(_ done: @escaping (CLIPadKeyboardSwitched) -> Void) {
        AppEngine.loop.onEngine { PadKeyboardService.shared.lang(done: done) }
    }
    package func keyboardType(_ text: String, _ done: @escaping (CLIPadKeyboardTyped) -> Void) {
        AppEngine.loop.onEngine { PadKeyboardService.shared.type(text, done: done) }
    }
    package func keyboardPage(emoji: Bool, _ done: @escaping (CLIPadKeyboardTurned) -> Void) {
        AppEngine.loop.onEngine { PadKeyboardService.shared.page(emoji: emoji, done: done) }
    }
    package func keyboardMove(_ way: String?, points: Double, _ done: @escaping (CLIPadKeyboardMoved) -> Void) {
        AppEngine.loop.onEngine { PadKeyboardService.shared.move(way.flatMap(PadKeyboard.Direction.init(rawValue:)), points: points, done: done) }
    }
    package func keyboardSize(_ percent: Int?, _ done: @escaping (CLIPadKeyboardSized) -> Void) {
        AppEngine.loop.onEngine { PadKeyboardService.shared.size(percent, done: done) }
    }
}
