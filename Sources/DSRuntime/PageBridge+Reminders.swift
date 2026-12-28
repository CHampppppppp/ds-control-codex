import DSConfig
import Foundation

/// CFG-REMIND · 提醒: the list's own commands. The list itself is written like any setting (`applyConfig` with
/// `reminders.items`); `previewReminder` is for the four built-in kinds.
extension PageBridge {
    package static let reminderCommands: [String: Command] = [
        /// 试听 any item through the real queue, cue and voice: its next voice in order, or `voice` (one of its voices) only.
        "testReminder": .init(["id"], optional: ["voice"]) { request in
            let voice = request.payload["voice"] as? String
            guard let id = request.payload["id"] as? String, Reminders.shared.test(id, voice: voice, at: AppEngine.clock.now) else {
                request.fail("INVALID_MESSAGE", L10n.t("app.bridge.reminders.voice.error")); return
            }
            request.finish(true, Reminders.shared.status)
        },
        /// A timer item's 开始 / 暂停 / 重置.
        "reminderTimer": .init(["id", "action"]) { request in
            guard let id = request.payload["id"] as? String,
                  let action = (request.payload["action"] as? String).flatMap(ReminderPlan.TimerAction.init(rawValue:)),
                  Reminders.shared.timer(id, action) else {
                request.fail("INVALID_MESSAGE", L10n.t("app.bridge.reminders.timer.error")); return
            }
            request.finish(true, Reminders.shared.status)
        },
        // TSK-REMIND R7: 试听 plays any reminder through the real queue, cue and voice.
        "previewReminder": .init(["kind"]) { request in
            guard let kind = (request.payload["kind"] as? String).flatMap(ReminderKind.init(rawValue:)) else {
                request.fail("INVALID_MESSAGE", L10n.t("app.appBridge.unknownReminder.error")); return
            }
            Reminders.shared.preview(kind, at: AppEngine.clock.now); request.finish(true, Reminders.shared.status)
        },
        "getReminders": .init([]) { request in request.finish(true, Reminders.shared.status) },
    ]
}
