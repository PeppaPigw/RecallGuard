import XCTest
@testable import RecallGuardStorage

final class KeychainSecurityTests: XCTestCase {
    func testMasterKeyStoreRoundTripAndDelete() throws {
        let service = "com.recallguard.tests.masterkey.\(UUID().uuidString)"
        let store = KeychainMasterKeyStore(service: service, account: "unit")

        let first = try store.loadOrCreateKey()
        let second = try store.loadOrCreateKey()

        XCTAssertEqual(first, second)
        XCTAssertEqual(first.count, 32)

        try store.deleteKey()
    }

    func testExternalAPIKeyStoreRoundTrip() throws {
        let prefix = "com.recallguard.tests.external.\(UUID().uuidString)"
        let store = ExternalAPIKeyStore(servicePrefix: prefix)

        try store.saveAPIKey("sk-test-key", provider: "openai")
        let loaded = try store.loadAPIKey(provider: "openai")
        XCTAssertEqual(loaded, "sk-test-key")

        try store.deleteAPIKey(provider: "openai")
        let afterDelete = try store.loadAPIKey(provider: "openai")
        XCTAssertNil(afterDelete)
    }
}
