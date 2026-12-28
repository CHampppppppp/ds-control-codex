import DSBase
import DSConfig
import Foundation

/// Reads only bundled, same-origin regular files. No URLSession or file URL access.
package final class AppResources {
    package struct Resource {package let data:Data,mime:String}
    package enum Failure:Error {case forbidden,missing,io}
    package let root:URL
    /// `connect-src blob:` is what lets the 3D model's embedded textures load: three.js decodes them by
    /// fetching blob URLs it made itself from the bundled GLB. Without it the controller renders untextured.
    package static let csp="default-src 'none'; script-src dscontrol:; style-src dscontrol: 'unsafe-inline'; img-src dscontrol: data: blob:; font-src dscontrol:; connect-src dscontrol: blob:; worker-src 'none'; frame-src 'none'; base-uri 'none'; form-action 'none'"
    package init(root:URL) {self.root=root}
    /// A note's image (design MEMO-MD): a regular file, not followed through a link, at most `most` bytes.
    package static func image(_ file:URL,most:Int) throws -> Resource {
        let mime=["png":"image/png","jpg":"image/jpeg","jpeg":"image/jpeg","gif":"image/gif","webp":"image/webp"]
        guard let type=mime[file.pathExtension.lowercased()],let facts=try? Files.facts(file.path),
              facts.kind == .file,facts.size<=Int64(most) else {throw Failure.forbidden}
        guard let data=try? Files.contents(of:file.path,most:most) else {throw Failure.io}
        return Resource(data:data,mime:type)
    }
    /// Design MEMO-MD R4: the image name in `dscontrol://memo/图片/<name>`; nil for any other address.
    package static func memoImageName(_ url:URL)->String? {
        guard url.scheme=="dscontrol",url.host=="memo",url.port==nil,url.user==nil,url.password==nil,url.query==nil,url.fragment==nil else {return nil}
        let pieces=url.pathComponents
        guard pieces.count==3,pieces[0]=="/",pieces[1]=="图片",MemoNote.imageName(pieces[2]) else {return nil}   // l10n: data (a name on disk and in note links, never translated)
        return pieces[2]
    }
    package var available:Bool {(try? read(URL(string:"dscontrol://app/index.html")!)) != nil}
    package static func allowed(_ url:URL) -> Bool {
        url.scheme=="dscontrol" && url.host=="app" && url.port==nil && url.user==nil && url.password==nil
    }
    /// What follows the last dot, lowercase; none for a name that begins with its only dot.
    private static func ending(_ name:String)->String {
        guard let dot=name.lastIndex(of:"."),dot != name.startIndex else {return ""}
        return name[name.index(after:dot)...].lowercased()
    }
    /// What follows a `#` is for the page itself (a window of the Agent's marks reads its name there).
    package func read(_ url:URL,method:String="GET") throws -> Resource {
        guard method=="GET",Self.allowed(url),url.query==nil,
              let components=URLComponents(url:url,resolvingAgainstBaseURL:false),
              let decoded=components.percentEncodedPath.removingPercentEncoding,
              decoded.first=="/",!decoded.contains("\\"),!decoded.contains("\0"),!decoded.contains("%") else {throw Failure.forbidden}
        let pieces=decoded.dropFirst().components(separatedBy:"/")
        guard !pieces.isEmpty,pieces.allSatisfy({!$0.isEmpty && $0 != "." && $0 != ".."}) else {throw Failure.forbidden}
        let mimeTypes=["html":"text/html; charset=utf-8","js":"text/javascript; charset=utf-8","css":"text/css; charset=utf-8",
                       "json":"application/json","glb":"model/gltf-binary","png":"image/png","svg":"image/svg+xml",
                       "jpg":"image/jpeg","jpeg":"image/jpeg","webp":"image/webp","woff2":"font/woff2","md":"text/plain; charset=utf-8"]
        guard let mime=mimeTypes[Self.ending(pieces.last!)] else {throw Failure.forbidden}
        do {return Resource(data:try Files.contents(in:root.path,at:pieces,most:64*1024*1024),mime:mime)}
        catch let failure as Files.Failure {
            switch failure.kind {
            case .missing:throw Failure.missing
            case .io,.changed:throw Failure.io
            default:throw Failure.forbidden
            }
        }
    }
}
