// The browser engine the app's pages run in (XP-207): one environment for the process, and a view for each page.
// Everything here is on the interface thread.
import CWinWeb
import Foundation
import WinSDK

public struct WindowsWebAnswer {
    public var data: Data, headers: [(String, String)]
    public init(data: Data, headers: [(String, String)]) { self.data = data; self.headers = headers }
}

/// The environment: made when the first view is asked for, shared by all of them.
public final class WindowsWebEnvironment: @unchecked Sendable {
    public let interface: WindowsInterface
    private let folder: String, scheme: String, origin: String, language: () -> String?
    private var handle: UnsafeMutableRawPointer?, asked = false, waiting: [(UnsafeMutableRawPointer?) -> Void] = []

    /// `folder`: the browser's own files (its caches; nothing a page stores is kept). `language`: read when it is made.
    public init(interface: WindowsInterface, folder: String, scheme: String, origin: String, language: @escaping () -> String?) {
        self.interface = interface; self.folder = folder; self.scheme = scheme; self.origin = origin; self.language = language
    }

    func ready(_ then: @escaping (UnsafeMutableRawPointer?) -> Void) {
        if let handle { then(handle); return }
        waiting.append(then)
        guard !asked else { return }
        asked = true
        CoInitializeEx(nil, DWORD(COINIT_APARTMENTTHREADED.rawValue))
        let context = Unmanaged.passRetained(self).toOpaque()
        let result = ds5_web_environment_open(wide(folder), wide(scheme), wide(origin), nil, language().map(wide), context) { context, result, handle in
            Unmanaged<WindowsWebEnvironment>.fromOpaque(context!).takeRetainedValue().made(handle, result)
        }
        if result < 0 { Unmanaged<WindowsWebEnvironment>.fromOpaque(context).release(); made(nil, result) }
    }
    private func made(_ handle: UnsafeMutableRawPointer?, _ result: Int32) {
        if handle == nil { print("⚠️ WebView2 0x" + String(UInt32(bitPattern: result), radix: 16)) }
        // One that failed is asked for again by the next view.
        self.handle = handle; asked = handle != nil
        let all = waiting
        waiting = []
        for then in all { then(handle) }
    }
}

/// The files dropped last on one of the program's pages, as macOS keeps them on its drag pasteboard. A page never learns
/// where they are; WebView2 tells it to whoever the page hands them to.
public enum WindowsDrop {
    nonisolated(unsafe) private static var last: [URL] = []
    private static let lock = NSLock()
    public static var files: [URL] { lock.withLock { last } }
    /// In every page, before its own scripts: the files are here before the page asks for "what was dropped".
    static let script = """
    document.addEventListener('drop', event => {
      const files = event.dataTransfer?.files
      if (files?.length) window.chrome.webview.postMessageWithAdditionalObjects({}, files)
    }, true)
    """
    static func add(_ file: URL, first: Bool) { lock.withLock { last = first ? [file] : last + [file] } }
}

/// One page's view in a window. `close` ends it for good; a new page is a new view.
final class WindowsWebView {
    struct Events {
        var message: (Data) -> Void, starting: (URL, _ reload: Bool) -> Bool, resource: (URL) -> WindowsWebAnswer?
        /// The page did not load, or its process went.
        var failed: () -> Void, terminated: () -> Void
        var loaded: () -> Void = {}
        /// The page asks for a window: ended once, with `Opening.refuse` or as the start of a new view. Nil: always refused.
        var opening: ((URL, Opening) -> Void)?
    }
    struct Opening {
        fileprivate let handle: UnsafeMutableRawPointer
        func refuse() { _ = ds5_web_opening_end(handle, nil) }
    }
    /// Where a view begins: at an address, or as the window another page asked for.
    enum Start { case url(String), opening(Opening) }
    private let events: Events
    private var view: UnsafeMutableRawPointer?, closed = false, made = false
    private var visible = false, bounds = RECT(), scale: Double?, background: (UInt8, UInt8, UInt8)?
    private var context: Unmanaged<WindowsWebView>?

    // Answers of scripts, by number: one whose view is closed first is never called.
    nonisolated(unsafe) private static var answers: [Int: (Data?) -> Void] = [:]
    nonisolated(unsafe) private static var asked = 0
    private var mine: Set<Int> = []

    /// `background`: nil lets what is behind the window show where the page paints nothing.
    init(_ environment: WindowsWebEnvironment, in window: HWND, scripts: [String], filter: String, start: Start, background: (UInt8, UInt8, UInt8)?, events: Events) {
        self.events = events; self.background = background
        if case .opening(let asked) = start { opening = asked }
        environment.ready { [weak self] handle in
            guard let self, !self.closed else { return }
            guard let handle else { events.failed(); return }
            self.open(handle, window, scripts, filter, start)
        }
    }

    private var opening: Opening?
    private var ready: () -> Void = {}
    private func open(_ environment: UnsafeMutableRawPointer, _ window: HWND, _ scripts: [String], _ filter: String, _ start: Start) {
        let context = Unmanaged.passRetained(self)
        self.context = context
        func of(_ context: UnsafeMutableRawPointer?) -> WindowsWebView { Unmanaged<WindowsWebView>.fromOpaque(context!).takeUnretainedValue() }
        ready = { [unowned self] in
            made = true
            ds5_web_set_background(view, background == nil ? 0 : 255, background?.0 ?? 0, background?.1 ?? 0, background?.2 ?? 0)
            ds5_web_set_bounds(view, bounds.left, bounds.top, bounds.right, bounds.bottom)
            if let scale { ds5_web_set_scale(view, scale) }
            ds5_web_set_visible(view, visible ? 1 : 0)
            ds5_web_add_filter(view, wide(filter))
            for script in scripts + [WindowsDrop.script] { ds5_web_add_startup_script(view, wide(script)) }
            let result = switch start {
            case .url(let url): ds5_web_navigate(view, wide(url))
            case .opening(let asked): ds5_web_opening_end(asked.handle, view)
            }
            opening = nil
            if result < 0 { events.failed() }
        }
        var callbacks = ds5_web_events()
        callbacks.context = context.toOpaque()
        callbacks.created = { context, result in
            let view = Unmanaged<WindowsWebView>.fromOpaque(context!).takeUnretainedValue()
            if result < 0 { print("⚠️ WebView2 0x" + String(UInt32(bitPattern: result), radix: 16)); view.events.failed() } else { view.ready() }
        }
        callbacks.message = { context, json in
            guard let json, let data = String(decodingCString: json, as: UTF16.self).data(using: .utf8) else { return }
            Unmanaged<WindowsWebView>.fromOpaque(context!).takeUnretainedValue().events.message(data)
        }
        callbacks.file = { _, path, first in
            if let path { WindowsDrop.add(URL(fileURLWithPath: String(decodingCString: path, as: UTF16.self)), first: first != 0) }
        }
        callbacks.starting = { context, uri, reload in
            guard let uri, let url = URL(string: String(decodingCString: uri, as: UTF16.self)) else { return 0 }
            return Unmanaged<WindowsWebView>.fromOpaque(context!).takeUnretainedValue().events.starting(url, reload != 0) ? 1 : 0
        }
        callbacks.navigated = { context, success, status in
            if success != 0 { Unmanaged<WindowsWebView>.fromOpaque(context!).takeUnretainedValue().events.loaded(); return }
            // 14: cancelled, by `starting` or by a newer navigation.
            guard status != 14 else { return }
            Unmanaged<WindowsWebView>.fromOpaque(context!).takeUnretainedValue().events.failed()
        }
        callbacks.resource = { context, uri, request in
            let view = Unmanaged<WindowsWebView>.fromOpaque(context!).takeUnretainedValue()
            guard let uri, let url = URL(string: String(decodingCString: uri, as: UTF16.self)), let answer = view.events.resource(url) else { return }
            let headers = answer.headers.map { $0.0 + ": " + $0.1 }.joined(separator: "\r\n")
            _ = answer.data.withUnsafeBytes { bytes in
                ds5_web_respond(view.view, request, bytes.bindMemory(to: UInt8.self).baseAddress, UInt32(bytes.count), 200, wide("OK"), wide(headers))
            }
        }
        callbacks.failed = { context, kind in
            // 0 the browser, 1 the page's process, 2 the page does not answer (it may again): COREWEBVIEW2_PROCESS_FAILED_KIND.
            guard kind == 0 || kind == 1 else { return }
            Unmanaged<WindowsWebView>.fromOpaque(context!).takeUnretainedValue().events.terminated()
        }
        if events.opening != nil {
            callbacks.opening = { context, uri, handle in
                guard let handle else { return }
                let asked = Opening(handle: handle)
                guard let uri, let url = URL(string: String(decodingCString: uri, as: UTF16.self)), let opening = Unmanaged<WindowsWebView>.fromOpaque(context!).takeUnretainedValue().events.opening else { asked.refuse(); return }
                opening(url, asked)
            }
        }
        let result = ds5_web_open(environment, UnsafeMutableRawPointer(window), &callbacks, &view)
        if result < 0 { events.failed() }
    }

    func close() {
        guard !closed else { return }
        closed = true
        ready = {}
        opening?.refuse(); opening = nil
        for id in mine { Self.answers[id] = nil }
        ds5_web_close(view)
        view = nil
        // Not inside one of its own callbacks' frames: they hold it unretained.
        let context = context
        self.context = nil
        DispatchQueue.global().asyncAfter(deadline: .now() + 1) { context?.release() }
    }

    func place(_ rect: RECT) { bounds = rect; if made { ds5_web_set_bounds(view, rect.left, rect.top, rect.right, rect.bottom) } }
    /// Pixels in a point of the page, in place of the screen's own.
    func size(_ scale: Double) { guard scale != self.scale else { return }; self.scale = scale; if made { ds5_web_set_scale(view, scale) } }
    func show(_ visible: Bool) { self.visible = visible; if made { ds5_web_set_visible(view, visible ? 1 : 0) } }
    func paint(_ colour: (UInt8, UInt8, UInt8)) { background = colour; if made { ds5_web_set_background(view, 255, colour.0, colour.1, colour.2) } }
    func focus() { if made { ds5_web_take_focus(view) } }
    func moved() { if made { ds5_web_parent_moved(view) } }

    /// `done` gets the script's value as JSON; nil when it could not run. Never called once the view is closed.
    func run(_ script: String, _ done: ((Data?) -> Void)? = nil) {
        guard made, !closed else { if !closed { done?(nil) }; return }
        guard let done else { ds5_web_execute(view, wide(script), nil, nil); return }
        Self.asked += 1
        let id = Self.asked
        mine.insert(id)
        Self.answers[id] = { [weak self] in self?.mine.remove(id); done($0) }
        let result = ds5_web_execute(view, wide(script), UnsafeMutableRawPointer(bitPattern: id)) { context, result, json in
            let answer = WindowsWebView.answers.removeValue(forKey: Int(bitPattern: context))
            answer?(result < 0 ? nil : json.flatMap { String(decodingCString: $0, as: UTF16.self).data(using: .utf8) })
        }
        if result < 0 { Self.answers.removeValue(forKey: id)?(nil) }
    }
}
