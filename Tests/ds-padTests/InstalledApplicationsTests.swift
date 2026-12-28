import XCTest
@testable import DSTesting
@testable import ds_pad

final class InstalledApplicationsTests:XCTestCase {
    func testFindsNestedAppBundleAndUsesBundleIdentifier() throws {
        let root=try ConfigFixture.directory()
        defer {try? FileManager.default.removeItem(at:root)}
        let app=root.appendingPathComponent("Nested/Sample.app")
        let contents=app.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at:contents,withIntermediateDirectories:true)
        let data=try PropertyListSerialization.data(fromPropertyList:["CFBundleIdentifier":"com.example.Sample","CFBundleName":"Sample App","CFBundlePackageType":"APPL"],format:.xml,options:0)
        try data.write(to:contents.appendingPathComponent("Info.plist"))
        let items=InstalledApplications.list(roots:[root],spotlightPaths:[])
        XCTAssertEqual(items,[.init(id:"com.example.Sample",name:"Sample App",path:app.path)])
    }
}
