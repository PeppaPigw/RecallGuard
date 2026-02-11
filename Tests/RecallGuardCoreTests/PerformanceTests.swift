import XCTest
@testable import RecallGuardCore

final class PerformanceTests: XCTestCase {
    func testRedactionPerformance() {
        let engine = RedactionEngine()
        let sample = String(repeating: "otp 123456 card 4111 1111 1111 1111 email test@example.com ", count: 100)

        measure {
            _ = engine.redact(text: sample)
        }
    }

    func testThermalBackoffApplies() async {
        let scheduler = AdaptiveScheduler(config: AdaptiveSchedulerConfig(baseInterval: 300, noChangeBackoff: [300, 600, 1200]))
        let decision = await scheduler.nextDecision(idle: false, locked: false, thermal: .serious)
        guard case let .capture(interval, reasons) = decision else {
            XCTFail("Expected capture decision")
            return
        }
        XCTAssertGreaterThanOrEqual(interval, 600)
        XCTAssertTrue(reasons.contains { $0.contains("thermal") || $0.contains("low_power") })
    }
}
