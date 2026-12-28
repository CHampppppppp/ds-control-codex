import XCTest
import Darwin
@testable import DSTesting
@testable import ds_pad

/// Links and pipes in the page's folder. Tests of the rest are in DSRuntimeTests.
final class AppResourcesTests: XCTestCase {
    // Design MEMO-MD R4: the preview reads a note's image only as dscontrol://memo/图片/<one plain image name>.
    func testNoteImagesAreServedOnlyByPlainNameAndAsRegularFiles() throws {
        for (text,name) in [("dscontrol://memo/%E5%9B%BE%E7%89%87/20261119-1.png","20261119-1.png"),("dscontrol://memo/图片/a.JPG","a.JPG")] {
            XCTAssertEqual(AppResources.memoImageName(try XCTUnwrap(URL(string:text))),name,text)
        }
        for text in ["dscontrol://app/图片/a.png","dscontrol://memo/图片/../a.png","dscontrol://memo/图片/x/a.png","dscontrol://memo/录音/a.png",
                     "dscontrol://memo/图片/a.md","dscontrol://memo/图片/a.png?x=1","dscontrol://memo:1/图片/a.png","https://memo/图片/a.png"] {
            XCTAssertNil(URL(string:text).flatMap(AppResources.memoImageName),text)
        }
        let dir=try ConfigFixture.directory();defer {try? FileManager.default.removeItem(at:dir)}
        let file=dir.appendingPathComponent("a.png"),link=dir.appendingPathComponent("b.png")
        try Data([7]).write(to:file);try FileManager.default.createSymbolicLink(at:link,withDestinationURL:file)
        XCTAssertEqual(try AppResources.image(file,most:1024).data,Data([7]));XCTAssertEqual(try AppResources.image(file,most:1024).mime,"image/png")
        XCTAssertThrowsError(try AppResources.image(link,most:1024));XCTAssertThrowsError(try AppResources.image(dir,most:1024))
    }
    func testSymlinksDirectoriesSpecialFilesAndUnknownTypesAreRejected() throws {
        let dir=try ConfigFixture.directory();defer {try? FileManager.default.removeItem(at:dir)}
        let root=dir.appendingPathComponent("ui"),outside=dir.appendingPathComponent("outside")
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)
        try FileManager.default.createDirectory(at:outside,withIntermediateDirectories:false)
        let victim=outside.appendingPathComponent("secret.js"),bytes=Data("secret".utf8);try bytes.write(to:victim)
        try FileManager.default.createSymbolicLink(at:root.appendingPathComponent("link.js"),withDestinationURL:victim)
        try FileManager.default.createSymbolicLink(at:root.appendingPathComponent("linked"),withDestinationURL:outside)
        try FileManager.default.createSymbolicLink(atPath:root.appendingPathComponent("broken.js").path,withDestinationPath:outside.appendingPathComponent("missing").path)
        try FileManager.default.createDirectory(at:root.appendingPathComponent("directory.js"),withIntermediateDirectories:false)
        XCTAssertEqual(mkfifo(root.appendingPathComponent("pipe.js").path,0o600),0)
        try bytes.write(to:root.appendingPathComponent("script.sh"))
        let resources=AppResources(root:root)
        for path in ["link.js","linked/secret.js","broken.js","directory.js","pipe.js","script.sh","missing.js"] {
            XCTAssertThrowsError(try resources.read(URL(string:"dscontrol://app/"+path)!),path)
        }
        let alias=dir.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at:alias,withDestinationURL:root)
        XCTAssertThrowsError(try AppResources(root:alias).read(URL(string:"dscontrol://app/index.html")!))
        XCTAssertEqual(try Data(contentsOf:victim),bytes)
    }
}
