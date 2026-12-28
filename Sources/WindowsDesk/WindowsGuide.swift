// What the first-run guide (GuideFlow, DSAudio) needs of Windows. Its window is DSApp's `GuidePage`.
import DSApp
import DSAudio
import DSRuntime
import Foundation
import PlatformWindows

extension GuideParts {
    package static let thisComputer: GuideParts = GuideParts(
        permissions: { ["microphone": WindowsPrivacy.microphone] }, doubao: { WindowsDoubao.installed() != nil }, open: {
            switch $0 {
            case .bluetooth: WindowsPanels.openBluetoothSettings()
            case .microphone: WindowsPanels.openMicrophoneSettings()
            case .accessibility, .inputMonitoring: break   // Windows asks for neither
            }
        }, driver: .here(.shared), document: (WindowsProgram.path as NSString).deletingLastPathComponent + "\\agent-setup.md",
        asked: .absent(because: "nothing here asks the person for anything at launch"))
}
