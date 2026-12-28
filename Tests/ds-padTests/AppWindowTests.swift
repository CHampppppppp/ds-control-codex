import AppKit
import XCTest
@testable import ds_pad

// The Mac's own of the main window. What it and its page tell each other is tested in DSRuntimeTests/AppWindowPageTests.
final class AppWindowTests:XCTestCase {
    // SHAPE-09: the title is not drawn, the page runs under the title bar, the lights stand in the middle of the top bar's
    // left end; the page is told where the lights end.
    func testTheLightsStandInTheTopBar() throws {
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:1180,height:780),styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false)
        window.title="DS Control Wireless"
        WindowShell.prepare(window)
        XCTAssertEqual(window.titleVisibility,.hidden)
        XCTAssertTrue(window.styleMask.contains(.fullSizeContentView))
        XCTAssertEqual(window.title,"DS Control Wireless","the Window menu and Mission Control still name it")
        let end=WindowShell.placeLights(window)
        let close=try XCTUnwrap(window.standardWindowButton(.closeButton)),zoom=try XCTUnwrap(window.standardWindowButton(.zoomButton))
        let box=close.convert(close.bounds,to:nil)
        XCTAssertEqual(box.minX,WindowShell.lightsLeft,accuracy:0.5)
        XCTAssertEqual(box.midY,window.frame.height-WindowShell.bar/2,accuracy:1,"centred in the bar")
        XCTAssertEqual(end,zoom.convert(zoom.bounds,to:nil).maxX,accuracy:0.5)
        XCTAssertTrue(WindowShell.script(lightsEnd:end).contains("'--lights-end', '\(Int(end))px'"))
    }
}
