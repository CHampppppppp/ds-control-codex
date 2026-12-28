import Foundation
import Network
import dnssd

/// macOS asks for Local Network access the first time an App browses Bonjour. Two-Mac handoff needs it,
/// so the packaged App browses once at launch, even with handoff off, and every permission is asked in one go.
/// There is no API that reads the setting; the browser's state is the only signal: `.ready` means allowed,
/// waiting on `PolicyDenied` means not allowed yet (denied, or the system prompt is still open).
final class LocalNetworkAccess {
    static let shared=LocalNetworkAccess()
    private var browser:NWBrowser?
    private(set) var permission="notRequested"
    var started:Bool {browser != nil}

    static func permission(for state:NWBrowser.State)->String? {
        switch state {
        case .ready:return "authorized"
        case .waiting(let error),.failed(let error):
            if case .dns(let code)=error,code==DNSServiceErrorType(kDNSServiceErr_PolicyDenied) {return "denied"}
            return nil
        default:return nil
        }
    }

    /// Kept running: the browser reports the change when the user allows access in System Settings.
    func start() {
        guard browser==nil else {return}
        let browser=NWBrowser(for:.bonjour(type:Handoff.Link.service,domain:nil),using:NWParameters())
        browser.stateUpdateHandler={[weak self] state in
            if let value=Self.permission(for:state) {self?.permission=value}
        }
        browser.start(queue:.main)
        self.browser=browser
    }
}
