import Foundation
import AppKit

/// Reads application bundles from the Mac's application locations and Spotlight index.
/// Bundle identifiers, rather than display names or paths, are the scene identity.
enum InstalledApplications {
    struct Item: Equatable {
        let id:String
        let name:String
        let path:String
        var object:[String:String] {["id":id,"name":name,"path":path]}
    }
    static func list(fileManager:FileManager = .default,home:URL = FileManager.default.homeDirectoryForCurrentUser,
                     roots requestedRoots:[URL]? = nil,spotlightPaths:[String]? = nil) -> [Item] {
        let roots=requestedRoots ?? [URL(fileURLWithPath:"/Applications"),URL(fileURLWithPath:"/System/Applications"),
                                     URL(fileURLWithPath:"/System/Library/CoreServices"),home.appendingPathComponent("Applications")]
        var urls=[URL]()
        for root in roots {
            guard let entries=fileManager.enumerator(at:root,includingPropertiesForKeys:[.isDirectoryKey],options:[.skipsHiddenFiles]) else {continue}
            while let url=entries.nextObject() as? URL {
                if url.pathExtension.lowercased() == "app" {urls.append(url);entries.skipDescendants()}
            }
        }
        for path in spotlightPaths ?? spotlight() where path.hasSuffix(".app") {
            urls.append(URL(fileURLWithPath:path))
        }
        var byID=[String:Item]()
        for url in urls {
            guard let bundle=Bundle(url:url),let id=bundle.bundleIdentifier,!id.isEmpty else {continue}
            let info=bundle.localizedInfoDictionary ?? bundle.infoDictionary ?? [:]
            let name=(info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String) ?? url.deletingPathExtension().lastPathComponent
            guard !name.isEmpty else {continue}
            let item=Item(id:id,name:name,path:url.path)
            if byID[id] == nil || url.path.hasPrefix(home.path) {byID[id]=item}
        }
        return byID.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    /// Scanning takes Spotlight up to seconds; the page asks often, so a list under a minute old is reused.
    private static var last:(at:Date,items:[Item])?
    private static let lock=NSLock()
    static func cached() -> [Item] {
        lock.lock();defer {lock.unlock()}
        if let last,AppEngine.clock.wallNow.timeIntervalSince(last.at)<60 {return last.items}
        let items=list();last=(AppEngine.clock.wallNow,items);return items
    }
    private static func spotlight() -> [String] {
        let task=Process()
        task.executableURL=URL(fileURLWithPath:"/usr/bin/mdfind")
        task.arguments=["-0","kMDItemContentType == 'com.apple.application-bundle'"]
        let pipe=Pipe();task.standardOutput=pipe;task.standardError=Pipe()
        guard (try? task.run()) != nil else {return []}
        let timer=DispatchSource.makeTimerSource(queue:.global(qos:.utility))
        timer.schedule(deadline:.now()+5)
        timer.setEventHandler {if task.isRunning {task.terminate()}}
        timer.resume()
        let data=pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit();timer.cancel()
        guard data.count<=4_000_000,let text=String(data:data,encoding:.utf8) else {return []}
        return text.split(separator:"\0").map(String.init)
    }
}
