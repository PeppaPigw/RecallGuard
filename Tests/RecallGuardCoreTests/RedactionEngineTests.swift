import XCTest
@testable import RecallGuardCore

final class RedactionEngineTests: XCTestCase {
    func testRedactsOTPAndCreditCard() {
        let engine = RedactionEngine()
        let input = "Your OTP is 123456. Card 4111 1111 1111 1111"

        let result = engine.redact(text: input)

        XCTAssertFalse(result.text.contains("123456"))
        XCTAssertFalse(result.text.contains("4111 1111 1111 1111"))
        XCTAssertTrue(result.text.contains("[REDACTED:OTP]"))
        XCTAssertTrue(result.text.contains("[REDACTED:CREDITCARD]"))
    }

    func testNeverStorePhraseSetsSkip() {
        let engine = RedactionEngine(config: RedactionConfig(skipSliceOnNeverStorePhrase: true))
        let result = engine.redact(text: "Project Athena", extraNeverStorePhrases: ["athena"])

        XCTAssertTrue(result.shouldSkip)
        XCTAssertTrue(result.privacyFlags.contains("never_store_phrase_redacted"))
    }
}
