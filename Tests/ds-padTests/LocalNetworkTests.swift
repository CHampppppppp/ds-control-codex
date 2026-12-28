import XCTest
import Network
import dnssd
@testable import ds_pad

final class LocalNetworkTests: XCTestCase {
    func testTheBrowserStateSaysWhetherLocalNetworkAccessIsAllowed() {
        XCTAssertEqual(LocalNetworkAccess.permission(for:.ready),"authorized")
        XCTAssertEqual(LocalNetworkAccess.permission(for:.waiting(.dns(DNSServiceErrorType(kDNSServiceErr_PolicyDenied)))),"denied")
        XCTAssertNil(LocalNetworkAccess.permission(for:.waiting(.dns(DNSServiceErrorType(kDNSServiceErr_NoSuchRecord)))))
        XCTAssertNil(LocalNetworkAccess.permission(for:.setup))
    }
}
