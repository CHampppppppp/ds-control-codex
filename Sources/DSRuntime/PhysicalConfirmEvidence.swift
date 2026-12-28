// PICK-GUARD: a hold a check refused is kept, so a real hand that was refused can be looked at and replayed as a test
// fixture (the checks were tuned on constructed samples; no recording from a controller existed, 2026-11-30). The file
// holds the raw input reports, the targets the person was asked for and the check that failed:
//
//     {"failure": "analog:ramp:l2", "transport": "bluetooth", "targets": {"left": 90, "right": 270},
//      "reports": [{"t": 0.0075, "hex": "31…"}, …]}
//
// Only this request's input reports from the controller (sticks, triggers, buttons, motion, touch, battery), seconds
// from the request's start; no serial, name or address. The newest few stay in Application Support; a refused hold
// is all that is written, never a confirmed one.

import DSBase
import DSProtocol
import Foundation
import PAL

extension PhysicalConfirm {
    package struct Evidence {
        package var failure: Failure
        package var transport: ControllerTransport
        package var targets: Targets
        package var reports: [(t: Double, bytes: [UInt8])]

        package static let folder = URL(fileURLWithPath: AppFolders.data() + "/physical-confirm", isDirectory: true)
        /// How many refused holds are kept.
        package static let kept = 5
        /// The fixed line the App log keeps (`AppLogEvent.confirmRefused`).
        package static let logLine = "物理确认没通过；这次的报告已留下"   // l10n: data (the App log's fixed line, matched by AppOutputFilter.whitelist)

        package init(failure: Failure, transport: ControllerTransport, targets: Targets, reports: [(t: Double, bytes: [UInt8])]) {
            self.failure = failure; self.transport = transport; self.targets = targets; self.reports = reports
        }

        package var json: Data {
            let reports = self.reports.map { ["t": ($0.t * 1e6).rounded() / 1e6, "hex": $0.bytes.map { String(format: "%02x", $0) }.joined()] as [String: Any] }
            let object: [String: Any] = ["failure": failure.description, "transport": transport.rawValue,
                                         "targets": ["left": targets.left, "right": targets.right], "reports": reports]
            return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
        }

        /// Writes `refused-<time>.json` into `folder` and keeps only the newest `kept`; returns the file.
        @discardableResult package func write(to folder: URL = Self.folder, at date: Date = AppEngine.clock.wallNow) throws -> URL {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
            let file = folder.appendingPathComponent("refused-\(formatter.string(from: date)).json")
            try json.write(to: file, options: .atomic)
            let old = try FileManager.default.contentsOfDirectory(atPath: folder.path)
                .filter { $0.hasPrefix("refused-") && $0.hasSuffix(".json") }.sorted().dropLast(Self.kept)
            for name in old { try? FileManager.default.removeItem(at: folder.appendingPathComponent(name)) }
            return file
        }

        /// The live keeper: written off the main thread; the App log gets one fixed line.
        package static func keep(_ evidence: Evidence) {
            DispatchQueue.global(qos: .utility).async {
                if (try? evidence.write()) != nil { print(logLine) }
            }
        }
    }
}
