import AppKit
import XCTest
@testable import ds_pad

// Design MEMO-RICH R3, R7: what the app takes from a drop (the drag pasteboard) or the open panel. Uses a real private
// pasteboard and real files.
final class DraggedFilesTests: XCTestCase {
    private var board:NSPasteboard!,folder:URL!
    override func setUpWithError() throws {
        board=NSPasteboard(name:.init("ds-pad-tests-\(UUID().uuidString)"))
        folder=FileManager.default.temporaryDirectory.appendingPathComponent("ds-pad-tests-\(UUID().uuidString)",isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
    }
    override func tearDown() {board.releaseGlobally();try? FileManager.default.removeItem(at:folder)}
    private var png:Data {
        let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:2,pixelsHigh:2,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        return rep.representation(using:.png,properties:[:])!
    }
    private func file(_ name:String,_ data:Data)throws->URL {let url=folder.appendingPathComponent(name);try data.write(to:url);return url}

    func testTakesEveryDroppedFileUnderItsOwnName() throws {
        let image=try file("截图 1.png",png),pdf=try file("季度 报告.pdf",Data("%PDF-1.4".utf8))
        let tiff=try file("扫描.tiff",NSBitmapImageRep(data:png)!.tiffRepresentation!),log=try file("run.log",Data("ok".utf8))
        let inner=folder.appendingPathComponent("文件夹",isDirectory:true)
        try FileManager.default.createDirectory(at:inner,withIntermediateDirectories:true)
        let cases:[(String,(NSPasteboard)->Void,[String])]=[
            ("an image from Finder",{$0.writeObjects([image as NSURL])},["截图 1.png"]),
            ("several files of any kind, in order",{$0.writeObjects([pdf as NSURL,image as NSURL,log as NSURL])},["季度 报告.pdf","截图 1.png","run.log"]),
            ("a TIFF file becomes PNG",{$0.writeObjects([tiff as NSURL])},["扫描.png"]),
            ("a folder is left out",{$0.writeObjects([inner as NSURL,log as NSURL])},["run.log"]),
            ("a web page's PNG picture",{$0.setData(self.png,forType:.png)},["图片.png"]),
            ("a web page's TIFF picture becomes PNG",{$0.setData(NSBitmapImageRep(data:self.png)!.tiffRepresentation!,forType:.tiff);$0.setString("<img src=x>",forType:.html)},["图片.png"]),
            ("plain words are no file",{$0.setString("/usr/bin/true",forType:.string)},[]),
        ]
        for (name,fill,expected) in cases {
            board.clearContents();fill(board)
            let files=try AppSystemAccess.files(on:board)
            XCTAssertEqual(files.map(\.name),expected,name)
            for file in files where file.name.hasSuffix(".png") {XCTAssertNotNil(NSBitmapImageRep(data:file.data),name)}
        }
        board.clearContents();board.writeObjects([pdf as NSURL])
        XCTAssertEqual(try AppSystemAccess.files(on:board).first?.data,Data("%PDF-1.4".utf8))
    }
}
