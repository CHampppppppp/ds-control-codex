// AppWindow.swift — the main window as the page sees it, on every system (XP-207's shared half): when it is shown, what
// it is sent (the status, the controller's live input, the interface mode, the answers to its messages) and in what
// order, and what happens when the page is loaded again. The window itself is an `AppWindowSurface`.
//
// macOS: ds-pad/AppWindow.swift (AppKit, WebKit).
import DSConfig
import Foundation

/// Takes a page's messages: `PageBridge`, or the app's own around it. Lives as long as one page.
package protocol PageReceiver:AnyObject {
    func receive(_ data:Data,mainFrame:Bool,origin:URL,respond:@escaping (Data)->Void)
    func invalidate()
}
extension PageBridge:PageReceiver {}

package struct AppWindowCallbacks {
    package var message:(Data,Bool,URL)->Void
    package var visibility:(Bool)->Void
    package var failed:()->Void
    package var terminated:()->Void
    package var retry:()->Void
    /// The app came to the front: what the status asks the system may have changed.
    package var stale:()->Void
}
/// The window and its web view: AppKit and WebKit on macOS, a window with WebView2 on Windows.
package protocol AppWindowSurface:AnyObject {
    func show()
    func load()
    func messaging(_ enabled:Bool)
    func activity(_ active:Bool,generation:Int,completion:@escaping (Bool)->Void)
    func fail()
    func send(_ data:Data,completion:@escaping ()->Void)
    /// TSK-PAD-NATIVE: the window is the key window of the active app, its page is ready, and no sheet or modal is up.
    var focused:Bool {get}
    /// The window is in front of everything (the active app's key window, not minimized), ready page or not.
    var inFront:Bool {get}
    func minimize()
}
extension AppWindowSurface {var focused:Bool {false};var inFront:Bool {false};func minimize() {}}

package final class AppWindow {
    private let resources:AppResources,makeBridge:()->PageReceiver,snapshot:()->[String:Any],liveInput:()->[String:Any]?
    private let create:(AppWindowCallbacks)->AppWindowSurface?
    private let tasks:ConnectionTasks,record:(AppLogEvent)->Void
    private var surface:AppWindowSurface?,bridge:PageReceiver?
    private var visible=false,failed=false,sampling=false,sending=false,resuming=false
    private var generation=0,sequence=0
    private var lastStatus:Data?,lastStatusAt = -Double.infinity,builtAt = -Double.infinity,zeroSent=false
    /// BT-CAPTURE D2: the whole status (permissions, helper, handoff addresses…) is built this often; the live input
    /// keeps the 30 Hz sample. The status asks the system several things, and the main thread also carries the
    /// controller's input.
    package static let statusEvery=0.25
    private var pendingStatus:Data?,pendingInput:Data?
    private var responses:[Data]=[]
    /// TSK-PAD-NATIVE (spec §7.1): `padMode` / `pad` / `padScroll`, sent ahead of status and live input.
    private var padQueue:[PadMessage]=[]
    private var padMode:PadMessage?
    private var wasFront=false
    /// The window came to the front or left it (the coordinator decides the interface mode from `front`).
    package var onFront:((Bool)->Void)?
    /// The page was loaded again (its `padReady` is gone with it).
    package var onReload:(()->Void)?
    package var front:Bool {visible && sampling && !failed && surface?.focused == true}
    /// Long-press PS: in front it goes away, otherwise it comes up.
    package var inFront:Bool {visible && surface?.inFront == true}
    package func minimize() {surface?.minimize()}
    package init(resources:AppResources,makeBridge:@escaping ()->PageReceiver,snapshot:@escaping ()->[String:Any],
                 liveInput:@escaping ()->[String:Any]?,scheduler:ConnectionScheduler = .live,
                 record:@escaping (AppLogEvent)->Void = {_ in},create:@escaping (AppWindowCallbacks)->AppWindowSurface?) {
        self.resources=resources;self.makeBridge=makeBridge;self.snapshot=snapshot;self.liveInput=liveInput
        self.tasks=ConnectionTasks(scheduler);self.record=record;self.create=create
    }
    package var available:Bool {resources.available}
    package func show() {
        guard available else {record(.uiUnavailable);return}
        if surface==nil {
            let callbacks=AppWindowCallbacks(message:{ [weak self] data,main,origin in
                guard let self,self.visible,!self.failed else {return}
                let token=self.generation
                self.bridge?.receive(data,mainFrame:main,origin:origin) { [weak self] response in
                    guard let self,self.visible,self.generation==token,self.responses.count<64 else {return}
                    self.responses.append(response);self.drain()
                }
            },visibility:{ [weak self] in self?.setVisible($0) },failed:{ [weak self] in self?.loadFailed() },
            terminated:{ [weak self] in self?.reload() },retry:{ [weak self] in self?.reload() },
            stale:{ [weak self] in self?.builtAt = -Double.infinity })
            guard let created=create(callbacks) else {record(.uiFailed);return}
            surface=created;bridge=makeBridge();created.load()
        }
        surface?.show()
    }
    private func stopSampling() {
        padQueue.removeAll()
        tasks.cancel();sampling=false;resuming=false;generation += 1;sending=false;pendingStatus=nil;pendingInput=nil
        responses.removeAll();lastStatus=nil;lastStatusAt = -Double.infinity;builtAt = -Double.infinity;zeroSent=false
    }
    private func setVisible(_ value:Bool) {
        guard visible != value || (value && !sampling && !resuming && !failed) else {return}
        visible=value
        if !value {
            stopSampling();checkFront();bridge?.invalidate();bridge=nil;surface?.messaging(false)
            let token=generation
            surface?.activity(false,generation:token) { [weak self] ok in
                guard let self,self.generation==token,!self.visible else {return}
                if !ok {self.loadFailed()}
            }
        } else if !failed {
            // Repeated show notifications must not create parallel resume requests.
            stopSampling();resuming=true;let token=generation
            if bridge==nil {bridge=makeBridge()}
            surface?.messaging(true)
            surface?.activity(true,generation:token) { [weak self] ok in
                guard let self,self.generation==token,self.visible,!self.failed else {return}
                guard ok else {self.loadFailed();return}
                self.resuming=false;self.sampling=true
                // A reloaded page starts without the mode: tell it again.
                if let mode=self.padMode,case .mode(true,_,_)=mode {self.padQueue.append(mode)}
                self.sample()
                self.tasks.add(1/30,repeating:1/30) { [weak self] in self?.sample() }
            }
        }
    }
    private func loadFailed() {
        guard !failed else {return}
        // A failed page stops sampling. Release its controller claim now, before retry can replay padMode.
        failed=true;stopSampling();checkFront();bridge?.invalidate();bridge=nil;surface?.messaging(false);surface?.fail();record(.uiFailed)
    }
    private func reload() {
        guard available else {loadFailed();record(.uiUnavailable);return}
        stopSampling();checkFront();bridge?.invalidate();bridge=makeBridge();failed=false
        onReload?()
        surface?.load()
        if visible {setVisible(true)}
    }
    private func event(_ type:String,_ payload:[String:Any]) -> Data? {
        try? JSONSerialization.data(withJSONObject:["version":1,"type":type,"payload":payload],options:.sortedKeys)
    }
    /// Spec §7.3: nothing after `padMode.active = false` but the next `padMode`; scrolls merge while waiting.
    package func pad(_ message:PadMessage) {
        if case .mode(let active,_,_)=message {
            if let padMode,padMode==message || (!active && { if case .mode(false,_,_)=padMode {return true};return false }()) {return}
            padMode=message
            if !active {padQueue.removeAll()}
        } else {
            guard case .mode(true,_,_)?=padMode else {return}
        }
        guard visible,sampling,!failed else {return}
        if case .scroll(let dx,let dy)=message,case .scroll(let x,let y)?=padQueue.last {padQueue[padQueue.count-1] = .scroll(dx:x+dx,dy:y+dy)}
        else if padQueue.count<64 {padQueue.append(message)}
        drain()
    }
    private func checkFront() {
        let now=front
        if now != wasFront {wasFront=now;onFront?(now)}
        // No controller sample to notice it (disconnected): leave the mode here.
        if !now,case .mode(true,let surface,let swap)?=padMode {pad(.mode(active:false,surface:surface,swapConfirm:swap))}
    }
    private func sample() {
        checkFront()
        guard visible,!failed else {return}
        let now=tasks.scheduler.now()
        if now-builtAt>=Self.statusEvery-1e-9 || now-lastStatusAt>=1 {
            builtAt=now
            if let status=event("status",snapshot()),status != lastStatus || now-lastStatusAt>=1 {
                pendingStatus=status;lastStatus=status;lastStatusAt=now
            }
        }
        if var input=liveInput() {
            sequence += 1;input["sequence"]=sequence;input["sampledAt"]=now
            pendingInput=event("liveInput",input);zeroSent=false
        } else if !zeroSent {
            sequence += 1;zeroSent=true
            pendingInput=event("liveInput",["sequence":sequence,"sampledAt":now,"buttons":[],
                "sticks":["left":["x":0,"y":0],"right":["x":0,"y":0]],"triggers":["l2":0,"r2":0]])
        }
        drain()
    }
    private func drain() {
        guard visible,!failed,!sending else {return}
        let data:Data
        if !responses.isEmpty {data=responses.removeFirst()}
        else if !padQueue.isEmpty,let encoded=try? JSONSerialization.data(withJSONObject:padQueue.removeFirst().object,options:.sortedKeys) {data=encoded}
        else if let status=pendingStatus {data=status;pendingStatus=nil}
        else if let input=pendingInput {data=input;pendingInput=nil}
        else {return}
        sending=true;let token=generation
        surface?.send(data) { [weak self] in
            guard let self,self.generation==token else {return}
            self.sending=false;self.drain()
        }
    }
    deinit {tasks.cancel();bridge?.invalidate();surface?.messaging(false)}
}

/// The page's top bar is the window's title bar, on both systems.
package enum AppWindowBar {
    /// The body of a function of `x` and `y`: true on an empty part of the bar, on nothing that can be pressed or typed into.
    package static let empty = "const at = document.elementFromPoint(x, y); return !!at && !!at.closest('[data-window-drag]') && !at.closest('button, a, input, select, textarea, [role], [tabindex], [contenteditable]')"
}

/// TASTE-703 (fix-language-loop): how the page and the window agree on the language lock across a restart. The page's
/// web storage is new with every load, so the window carries the lock: the page navigates to
/// `index.html?language=<lock>`, the window starts a new page and tells it the lock before any of its scripts run.
package enum AppWindowLanguage {
    package static let values:Set<String>=[L10n.sourceLanguage,"en","system"]
    /// `dscontrol://app/index.html?language=<lock>`: the page asks to start again in that language. Nil for anything else.
    /// REFIT (语言原地换): `&at=<page>/<section>/<setting>` may follow: where the player was, handed to the new page so it
    /// opens there. Plain names only; anything else refuses the whole request.
    package static func request(_ url:URL)->String? {parsed(url)?.language}
    package static func place(_ url:URL)->String? {parsed(url)?.at}
    private static func parsed(_ url:URL)->(language:String,at:String?)? {
        guard AppResources.allowed(url),url.path=="/index.html",url.fragment==nil,
              let items=URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems,(1...2).contains(items.count),
              items[0].name=="language",let value=items[0].value,values.contains(value) else {return nil}
        guard items.count==2 else {return (value,nil)}
        guard items[1].name=="at",let at=items[1].value,at.range(of:#"^[A-Za-z0-9._-]{1,48}(/[A-Za-z0-9._-]{0,48}){0,2}$"#,options:.regularExpression) != nil else {return nil}
        return (value,at)
    }
    /// What the page reads before anything else (`ui/src/i18n`): the lock to start in, and the lock it asked for, so it
    /// asks for the same one at most once; and the system it runs on (`core/hostKeys`), whose words much of the page
    /// reads once, when it is built.
    package static func script(asked:String?,locked:String?,at:String?=nil)->String {
        let value:[String:Any]=["lock":asked ?? locked ?? "system","asked":asked ?? NSNull(),"at":at ?? NSNull(),"system":KeyCatalog.System.current.rawValue]
        let json=(try? JSONSerialization.data(withJSONObject:value,options:.sortedKeys)).flatMap {String(data:$0,encoding:.utf8)} ?? "{}"
        return "Object.defineProperty(window, '__dsControlLanguage', {value: Object.freeze(\(json)), writable: false, configurable: false});"
    }
}

