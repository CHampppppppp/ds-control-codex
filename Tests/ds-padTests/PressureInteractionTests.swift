import XCTest
import Darwin
@testable import DSTesting
@testable import ds_pad

/// The preview goes to the terminal once: only here can what is printed be read back. Tests of the rest are in DSRuntimeTests.
final class PressureInteractionTests: XCTestCase {
    func testHalfPressPreviewIsOneTerminalNoticeWithoutKeys() throws {
        let rig=MacConnectionRig(), pipe=Pipe(); rig.connect(); defer { rig.close() }
        var sample=DesktopInput.Snapshot()
        func send(_ next:DesktopInput.Snapshot,after delay:Double=0.01,cause:DesktopInput.Cause = .input) { sample=next; rig.clock.now += delay; rig.input(next,cause:cause) }
        fflush(stdout)
        let saved=dup(STDOUT_FILENO); XCTAssertGreaterThanOrEqual(saved,0)
        guard saved>=0 else { return }
        XCTAssertGreaterThanOrEqual(dup2(pipe.fileHandleForWriting.fileDescriptor,STDOUT_FILENO),0)
        send(.init()); send(.init(buttons:[.l1])); send(sample,after:0.251,cause:.tick)
        XCTAssertEqual(Desktop.session.state.layer,.macro)
        send(.init(buttons:[.l1,.down]))
        XCTAssertEqual(rig.hardware.reports.last?.1[11],0x25,"must actually establish confirmation wall")
        sample.r2=0.5; send(sample)
        for _ in 0..<10 { sample.r2=0.51; send(sample); send(sample,cause:.tick) }
        fflush(stdout); _=dup2(saved,STDOUT_FILENO); close(saved)
        try pipe.fileHandleForWriting.close()
        let output=String(decoding:pipe.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self)
        XCTAssertEqual(output.components(separatedBy:"半按预览").count-1,1)
        XCTAssertFalse(rig.events.contains { [.keyDown,.keyUp,.flagsChanged].contains($0.type) && KeyboardEventObservation.code($0) != 12 })
    }
}
