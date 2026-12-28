import DSConfig
import Foundation

/// AC-COVER B2: the page's Profile manual asks the one describer (`KeyFacts`, the same `dsctl keys` reads) what each
/// app's keys are. The page sends its draft; a draft the validator refuses gets its field errors back, and the page
/// keeps the facts it had, marked as not current. PF-01: Global's own keys (where it differs from shipped) come too.
extension PageBridge {
    package static let keyFactCommands: [String: Command] = [
        "describeKeys": .init(["config"]) { request in
            guard let object = request.payload["config"] as? [String: Any],
                  let data = try? JSONSerialization.data(withJSONObject: object, options: .sortedKeys) else {
                request.fail("INVALID_MESSAGE", L10n.t("app.appBridge.configShape.error")); return
            }
            do {
                let c = try Configuration.validated(data, complete: true)
                request.finish(true, ["valid": true, "layers": KeyFacts.json(c, raw: object), "global": KeyFacts.global(c, raw: object).json])
            } catch {
                request.finish(true, ["valid": false, "fields": Configuration.fieldErrors(error)])
            }
        },
    ]
}
