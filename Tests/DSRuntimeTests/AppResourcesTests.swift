import DSConfig
import XCTest
@testable import DSRuntime
@testable import DSTesting

final class AppResourcesTests:XCTestCase {
    func testBundledFilesAndMIMETypesIncludingEncodedSpace() throws {
        let dir=try ConfigFixture.directory();defer {try? FileManager.default.removeItem(at:dir)}
        let resources=AppResources(root:dir)
        let files=["index.html":"text/html","assets/two words.js":"text/javascript","assets/app.css":"text/css","model.glb":"model/gltf-binary","image.png":"image/png","notice.md":"text/plain"]
        for (path,mime) in files {
            let url=dir.appendingPathComponent(path)
            try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
            let bytes=Data(("resource:"+path).utf8);try bytes.write(to:url)
            let source=URL(string:"dscontrol://app/"+path.addingPercentEncoding(withAllowedCharacters:.urlPathAllowed)!)!
            let result=try resources.read(source)
            XCTAssertEqual(result.data,bytes);XCTAssertTrue(result.mime.hasPrefix(mime))
        }
        XCTAssertTrue(resources.available)
        try FileManager.default.removeItem(at:dir.appendingPathComponent("index.html"));XCTAssertFalse(resources.available)
        XCTAssertTrue(AppResources.csp.contains("default-src 'none'"));XCTAssertFalse(AppResources.csp.contains("https:"))
        // The model's textures are fetched from blob URLs the page itself creates; nothing remote is opened up.
        XCTAssertTrue(AppResources.csp.contains("connect-src dscontrol: blob:;"))
    }
    func testMalformedTraversalExternalDestinationsAndMethodsCannotReadVictim() throws {
        let dir=try ConfigFixture.directory();defer {try? FileManager.default.removeItem(at:dir)}
        let root=dir.appendingPathComponent("ui"),victim=dir.appendingPathComponent("victim.js")
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)
        let bytes=Data("private-victim".utf8);try bytes.write(to:victim)
        let resources=AppResources(root:root)
        for path in ["../victim.js","%2e%2e/victim.js","%252e%252e/victim.js","assets/../victim.js","./victim.js","assets//victim.js",
                     "%2F..%2Fvictim.js","%5cvictim.js","%00victim.js","%FF.js","/victim.js","victim.js?url=https://evil","victim.js#fragment"] {
            let source=try XCTUnwrap(URL(string:"dscontrol://app/"+path))
            XCTAssertThrowsError(try resources.read(source),path)
            XCTAssertEqual(try Data(contentsOf:victim),bytes)
        }
        for source in ["https://app/victim.js","http://app/victim.js","ws://app/victim.js","wss://app/victim.js","file:///victim.js", "dscontrol://evil/victim.js","dscontrol://app:99/victim.js","dscontrol://user@app/victim.js"] {
            XCTAssertThrowsError(try resources.read(URL(string:source)!),source)
        }
        try Data("local".utf8).write(to:root.appendingPathComponent("index.html"))
        for method in ["POST","PUT","DELETE","HEAD"] {XCTAssertThrowsError(try resources.read(URL(string:"dscontrol://app/index.html")!,method:method))}
        XCTAssertEqual(try Data(contentsOf:victim),bytes)
    }
}
