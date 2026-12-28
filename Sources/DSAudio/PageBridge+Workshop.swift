import DSConfig
import DSRuntime
import Foundation

/// CFG-REMIND · Workshop: the voice editor's commands. Audio stays in the App (`Workshop.swift`); the page sends edit
/// lists of `{source, start, end}` (seconds) and gets back summaries.
extension PageBridge {
    package static func segments(_ value: Any?) -> [WorkshopAudio.Segment]? {
        guard let list = value as? [[String: Any]], list.count <= Workshop.maxSegments else { return nil }
        var segments: [WorkshopAudio.Segment] = []
        for item in list {
            guard let source = item["source"] as? String, source.count <= 64,
                  let start = (item["start"] as? NSNumber)?.doubleValue, let end = (item["end"] as? NSNumber)?.doubleValue,
                  start.isFinite, end.isFinite, start >= 0, end >= start, end <= Assets.rawSeconds else { return nil }
            segments.append(.init(source: source, start: start, end: end))
        }
        return segments
    }
    package static func workshop(_ request: Request, _ body: () throws -> [String: Any]) {
        do { request.finish(true, try body()) } catch { request.fail("IO_ERROR", error.localizedDescription) }
    }

    package static let workshopCommands: [String: Command] = [
        /// `source`: "panel" (the open panel) or "drop" (the files just dropped on the page).
        "workshopImport": .init(["source"]) { request in
            workshop(request) { ["sources": try Workshop.shared.importFiles(dropped: request.payload["source"] as? String == "drop")] }
        },
        "workshopRecord": .init(["action"], optional: ["from"]) { request in
            switch request.payload["action"] as? String {
            case "start": workshop(request) { try Workshop.shared.startRecording(); return ["recording": true] }
            case "stop": workshop(request) { ["source": try Workshop.shared.stopRecording() ?? NSNull()] }
            // REC-LEVEL: the live strip polls this while it records.
            case "level": workshop(request) { Workshop.shared.level(from: request.payload["from"] as? Int ?? 0) }
            default: request.fail("INVALID_MESSAGE", L10n.t("app.bridge.workshop.recordAction.error"))
            }
        },
        "workshopPlay": .init(["segments"], optional: ["from", "to", "output"]) { request in
            guard let segments = segments(request.payload["segments"]) else { request.fail("INVALID_MESSAGE", L10n.t("app.bridge.workshop.segments.error")); return }
            let asked = request.payload["output"] as? String ?? Workshop.Output.controller.text
            guard let output = Workshop.Output(asked) else { request.fail("INVALID_MESSAGE", L10n.t("app.bridge.workshop.unknown.error")); return }
            workshop(request) {
                let played = try Workshop.shared.play(segments, from: (request.payload["from"] as? NSNumber)?.doubleValue,
                                                      to: (request.payload["to"] as? NSNumber)?.doubleValue,
                                                      on: output)
                return ["seconds": played.seconds, "output": played.output]
            }
        },
        /// The outputs this computer has now, by the names the system shows. Read off the main thread: the system may take its time.
        "workshopOutputs": .init([]) { request in
            let outputs = Workshop.shared.port.outputs
            DispatchQueue.global(qos: .userInitiated).async {
                let found = outputs().map { ["id": $0.uid, "name": $0.name] }
                AppEngine.loop.post { request.finish(true, ["outputs": found]) }
            }
        },
        "workshopStop": .init([]) { request in Workshop.shared.stop(); request.finish(true, [:]) },
        "workshopSave": .init(["name", "segments"]) { request in
            guard let name = request.payload["name"] as? String, let segments = segments(request.payload["segments"]) else {
                request.fail("INVALID_MESSAGE", L10n.t("app.bridge.workshop.save.error")); return
            }
            workshop(request) { let saved = try Workshop.shared.save(name: name, segments); return ["path": saved.path, "seconds": saved.seconds, "warning": saved.warning as Any? ?? NSNull()] }
        },
        /// `path` null starts empty.
        "workshopOpen": .init(["path"]) { request in
            let path = request.payload["path"] as? String
            guard path != nil || request.payload["path"] is NSNull else { request.fail("INVALID_MESSAGE", L10n.t("app.bridge.workshop.path.error")); return }
            workshop(request) {
                let opened = try Workshop.shared.open(path)
                return ["name": opened.name, "sources": opened.sources,
                        "segments": opened.segments.map { ["source": $0.source, "start": $0.start, "end": $0.end] }]
            }
        },
        "workshopList": .init([]) { request in request.finish(true, ["voices": Workshop.shared.list(), "limit": Assets.voiceSeconds]) },
        /// The page's actions' voice-coil cues (`WorkshopNames.swift`).
        "workshopEvent": .init(["name"]) { request in
            guard let name = request.payload["name"] as? String, WorkshopCue.allCases.contains(where: { $0.event == name }) else {
                request.fail("INVALID_MESSAGE", L10n.t("app.bridge.workshop.unknown.error")); return
            }
            request.finish(true, ["played": HapticEvents.shared.emit(name)])
        },
    ]
}
