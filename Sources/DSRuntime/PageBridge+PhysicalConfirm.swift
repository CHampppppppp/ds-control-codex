import Foundation

/// PICK-GUARD: the physical confirmation's page commands. The page reads the state and can cancel; nothing here can
/// confirm (only the controller's raw reports move a request forward). `physicalConfirmTrial` starts a request whose
/// subject no owner redeems, for the Lab's 「试一次」: it confirms nothing.
extension PageBridge {
    package static let physicalConfirmTrialSubject = "lab-trial"
    package static let physicalConfirmCommands: [String: Command] = [
        "physicalConfirmState": .init([]) { request in request.finish(true, physicalConfirmState(PhysicalConfirm.shared)) },
        "physicalConfirmCancel": .init([]) { request in PhysicalConfirm.shared.cancel(); request.finish(true, [:]) },
        "physicalConfirmTrial": .init([]) { request in
            let started = PhysicalConfirm.shared.request(.init(prompt: "lab.confirm.trial.title",
                                                               subject: physicalConfirmTrialSubject)) { _ in } != nil
            request.finish(true, ["started": started])
        },
    ]

    package static func physicalConfirmState(_ confirm: PhysicalConfirm) -> [String: Any] {
        let status = confirm.status, tuning = confirm.tuning
        func point(_ p: SIMD2<Double>) -> [String: Double] { ["x": p.x, "y": p.y] }
        var result: [String: Any] = [
            "active": status.prompt != nil,
            "sticks": ["left": point(status.sticks.left), "right": point(status.sticks.right)],
            "triggers": ["l2": status.triggers.l2, "r2": status.triggers.r2],
            "inRange": ["left": status.inRange.left, "right": status.inRange.right, "l2": status.inRange.l2, "r2": status.inRange.r2],
            "progress": status.progress, "remaining": status.remaining, "timeout": status.timeout,
            "gesture": ["magnitude": tuning.magnitude, "tolerance": tuning.tolerance,
                        "band": [tuning.band.lowerBound, tuning.band.upperBound]],
        ]
        if let prompt = status.prompt { result["prompt"] = prompt }
        if let targets = status.targets { result["targets"] = ["left": targets.left, "right": targets.right] }
        if let why = status.unavailable { result["unavailable"] = why.rawValue }
        if let last = status.last {
            var entry: [String: Any] = ["outcome": last.outcome.kind, "prompt": last.prompt, "at": last.at]
            if let reason = last.outcome.reason { entry["reason"] = reason }
            if case .untrusted(let failure) = last.outcome {
                entry["detail"] = failure.detail
                if let subject = failure.subject { entry["subject"] = subject }
            }
            result["last"] = entry
        }
        return result
    }
}
