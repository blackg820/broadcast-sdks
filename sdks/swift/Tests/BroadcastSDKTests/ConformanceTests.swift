import XCTest
@testable import BroadcastSDK

final class ConformanceTests: XCTestCase {
    func testValidationRedactionAndWebhook() throws {
        XCTAssertThrowsError(try BroadcastClient(apiKey: "", baseURL: "https://broadcast.blackt.uk"))
        XCTAssertThrowsError(try BroadcastClient(apiKey: "bc_live_test_key", baseURL: "http://remote.example"))
        let c = try BroadcastClient(apiKey: "bc_live_secret_xyz", baseURL: "https://broadcast.blackt.uk")
        XCTAssertFalse(c.description.contains("bc_live_secret_xyz"))
        XCTAssertTrue(c.description.contains("[REDACTED]"))
        XCTAssertTrue(BroadcastClient.verifyWebhookSecret(received: "whsec_abc", expected: "whsec_abc"))
        XCTAssertFalse(BroadcastClient.verifyWebhookSecret(received: "whsec_abc", expected: "whsec_bad"))
    }
}
