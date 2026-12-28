import DSBase
import Foundation

package enum AppStartError:Error {case busy,storage,lock}

/// Filesystem boundary is injectable; filtering and storage both run through real production code.
package struct AppLogIO {
    package let move:(URL,URL)throws->Void,remove:(URL)throws->Void,write:(FileHandle,Data)throws->Void
    package init(move:@escaping(URL,URL)throws->Void = {try FileManager.default.moveItem(at:$0,to:$1)},
         remove:@escaping(URL)throws->Void = {try FileManager.default.removeItem(at:$0)},
         write:@escaping(FileHandle,Data)throws->Void = {try $0.write(contentsOf:$1)}) {
        self.move=move;self.remove=remove;self.write=write
    }
}

package final class AppLogStore {
    private let root:URL,limit:Int,copies:Int,io:AppLogIO,name:String
    private var file:FileHandle?
    private var bytes=0
    package private(set) var paused=false
    package init(root:URL,limit:Int=1048576,copies:Int=5,io:AppLogIO=AppLogIO(),name:String="runtime.log") throws {
        guard limit>0,copies>0,copies<=5 else {throw AppStartError.storage}
        self.root=root;self.limit=limit;self.copies=copies;self.io=io;self.name=name
        try Files.makePrivateFolder(root.path)
        guard let folder=try Files.facts(root.path),folder.kind == .folder,folder.ownedByThisUser else {throw AppStartError.storage}
        for i in 0..<copies {
            if let size=try size(i),size>limit {try io.remove(path(i))}
        }
        try open()
    }
    private func path(_ index:Int)->URL {root.appendingPathComponent(index==0 ? name:"\(name).\(index)")}
    private func size(_ index:Int)throws->Int? {
        guard let facts=try Files.facts(path(index).path) else {return nil}
        guard facts.kind == .file,facts.ownedByThisUser,facts.size>=0 else {throw AppStartError.storage}
        return Int(facts.size)
    }
    private func open() throws {
        file=try Files.openAppending(path(0).path)
        bytes=try size(0) ?? 0
    }
    private func rotate() throws {
        try file?.close();file=nil
        if try size(copies-1) != nil {try io.remove(path(copies-1))}
        if copies>1 {
            for i in stride(from:copies-2,through:0,by:-1) {
                if try size(i) != nil {try io.move(path(i),path(i+1))}
            }
        }
        try open()
    }
    package func append(_ event:AppLogEvent) {append(line:event.rawValue)}
    package func append(line:String) {
        guard !paused else {return}
        var data=Data((line+"\n").utf8)
        do {
            while !data.isEmpty {
                if bytes>=limit {try rotate()}
                let amount=min(data.count,limit-bytes)
                guard let file else {throw AppStartError.storage}
                try io.write(file,Data(data.prefix(amount)))
                bytes += amount;data.removeFirst(amount)
            }
        } catch {paused=true;try? file?.close();file=nil}
    }
    deinit {try? file?.close()}
}

/// Design 15: the key log. What the controller pressed, what each held-back key was decided to be, and what ran.
/// Controller input names and action IDs only, never typed text. Off by default and on only until the app quits;
/// `keys.log` beside `runtime.log`, 16 KB × 2, so it keeps the last few hundred lines and deletes the older ones itself.
package final class KeyLog: KeyLogging {
    package static let shared=KeyLog()
    package init() {}
    package static let kept=50
    private let writer=DispatchQueue(label:"DS Control.key-log",qos:.utility)
    private var root:URL?,store:AppLogStore?
    /// Main thread only.
    package var enabled=false {didSet {
        guard enabled,let root else {return}
        writer.async {if self.store==nil {self.store=try? AppLogStore(root:root,limit:16384,copies:2,name:"keys.log")}}
    }}
    private let clock:DateFormatter={let f=DateFormatter();f.locale=Locale(identifier:"en_US_POSIX");f.dateFormat="HH:mm:ss.SSS";return f}()
    /// The latest lines, oldest first; main thread only.
    package private(set) var recent:[String]=[]
    package func start(root:URL) {self.root=root}
    package func record(_ text:String) {
        guard enabled else {return}
        let line=clock.string(from:AppEngine.clock.wallNow)+" "+text
        recent.append(line);if recent.count>Self.kept {recent.removeFirst(recent.count-Self.kept)}
        writer.async {self.store?.append(line:line)}
    }
}
