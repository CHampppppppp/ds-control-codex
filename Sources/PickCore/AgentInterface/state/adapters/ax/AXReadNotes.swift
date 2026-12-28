// PICK-EGO (spec 03 "后端适配器"): what an AX read skipped, guessed or switched, as brief notes in human words. A read
// that is partial says so; nothing about how the tree was read is kept silent.
import DSBase
import DSConfig
import DSProtocol
import DSRuntime
import Foundation
import PAL

extension AgentPickService {
    package static func axReadNotes(_ stats: PickSnapshot.Stats) -> [String] {
        var notes: [String] = []
        if stats.timedOut { notes.append(cliMsg("cli.pick.read.axTimedOut.status")) }
        if stats.capped { notes.append(cliMsg("cli.pick.read.axCapped.status", ["count": stats.nodes])) }
        if stats.switched { notes.append(cliMsg("cli.pick.read.axSwitched.status")) }
        if stats.switchRefused { notes.append(cliMsg("cli.pick.read.axSwitchRefused.status")) }
        if stats.windowSource != nil { notes.append(cliMsg("cli.pick.read.axOtherWindow.status")) }
        if stats.rootedAtMenu {
            notes.append(cliMsg("cli.pick.read.axMenu.status", ["title": stats.menuTitle ?? "-"]))
        }
        if stats.leftMenu { notes.append(cliMsg("cli.pick.read.axLeftMenu.status")) }
        if stats.droppedSubtrees > 0 {
            notes.append(cliMsg("cli.pick.read.axDropped.status", ["count": stats.droppedSubtrees]))
        }
        if stats.unreadActions > 0 {
            notes.append(cliMsg("cli.pick.read.axUnreadActions.status", ["count": stats.unreadActions]))
        }
        if stats.acceptedPending { notes.append(cliMsg("cli.pick.read.axStillLoading.status")) }
        return notes
    }
}
