import XCTest
@testable import RecallGuardCore

final class RedactionRegressionTests: XCTestCase {
    func testRegressionCorpus() {
        let engine = RedactionEngine()
        let corpus: [(input: String, expected: String)] = [
            ("Code: 654321", "[REDACTED:OTP]"),
            ("SSN 123-45-6789", "[REDACTED:SSN]"),
            ("Card 4242 4242 4242 4242", "[REDACTED:CREDITCARD]"),
            ("Email: person@example.com", "[REDACTED:EMAIL]"),
            ("Phone: (415) 555-1212", "[REDACTED:PHONE]"),
            ("Token sk_abcdefghijklmnopqrstuvwxyz12345", "[REDACTED:APIKEY]"),
        ]

        for row in corpus {
            let result = engine.redact(text: row.input)
            XCTAssertTrue(result.text.contains(row.expected), "Input failed: \(row.input)")
        }
    }
}
