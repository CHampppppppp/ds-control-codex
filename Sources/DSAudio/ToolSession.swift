// AC-CLI: one `dsctl` call over the local channel (design 1.4), the same on every system. Listening, and letting only this
// user in, are the system's (macOS: ds-pad/ToolService.swift).
import DSBase
import DSConfig
import DSRuntime
import Foundation
import PAL
import WebWire

package enum ToolSession {
    /// One connection, off the engine: read one request (within the connection's time limit, at most `maxRequest`), answer
    /// on the engine, stream any progress, write, close. `finished` is called once, after the answer went out.
    package static func serve(_ connection: any LocalConnection,
                              handle: @escaping (_ request: CLIRequest, _ onProgress: @escaping (String) -> Void, _ done: @escaping (CLIReply) -> Void) -> Void,
                              finished: @escaping (CLIRequest?, CLIReply) -> Void) {
        let writing = DispatchQueue(label: "ds-control.tool-service.conn")
        var closed = false
        func sendProgress(_ message: String) {
            writing.async {
                guard !closed else { return }
                if let frame = try? WebWire.frame(ToolWire.progressFrame(message)) { _ = connection.write(frame) }
            }
        }
        func reply(_ answer: CLIReply, to request: CLIRequest?) {
            writing.async {
                guard !closed else { return }
                closed = true
                var object = answer.json
                object["v"] = ToolWire.version
                if let frame = try? WebWire.frame(object) { _ = connection.write(frame) }
                connection.close()
                finished(request, answer)
            }
        }
        func broken() { reply(ToolWire.broken, to: nil) }

        var decoder = WebWire.Decoder(), received = 0
        while true {
            guard case .bytes(let bytes) = connection.read(most: 65536) else { broken(); return }
            received += bytes.count
            guard received <= ToolWire.maxRequest else { broken(); return }
            guard let payloads = try? decoder.append(bytes) else { broken(); return }
            guard let first = payloads.first else { continue }
            let request: CLIRequest
            do { request = try ToolWire.parse(try WebWire.object(first)) } catch {
                reply((error as? CLIProblem).map { CLIReply.refused($0, write: false) } ?? ToolWire.broken, to: nil); return
            }
            AppEngine.loop.post {
                handle(request, sendProgress) { answer in reply(answer, to: request) }
            }
            return
        }
    }
}
