import XCTest
@testable import RecallGuardCore

final class AdaptiveSchedulerTests: XCTestCase {
    func testNoChangeBackoffEscalatesAndResets() async {
        let scheduler = AdaptiveScheduler(config: AdaptiveSchedulerConfig(baseInterval: 300, noChangeBackoff: [300, 600, 1200]))

        let first = await scheduler.nextDecision(idle: false, locked: false, thermal: .nominal)
        assertInterval(first, expected: 300)

        await scheduler.registerNoChange()
        let second = await scheduler.nextDecision(idle: false, locked: false, thermal: .nominal)
        assertInterval(second, expected: 600)

        await scheduler.registerNoChange()
        let third = await scheduler.nextDecision(idle: false, locked: false, thermal: .nominal)
        assertInterval(third, expected: 1200)

        await scheduler.resetNoChangeBackoff()
        let reset = await scheduler.nextDecision(idle: false, locked: false, thermal: .nominal)
        assertInterval(reset, expected: 300)
    }

    func testIdleSkipsCapture() async {
        let scheduler = AdaptiveScheduler()
        let decision = await scheduler.nextDecision(idle: true, locked: false, thermal: .nominal)

        guard case .skip = decision else {
            XCTFail("Expected skip")
            return
        }
    }

    func testBaseIntervalUpdateRescalesBackoffLevels() async {
        let scheduler = AdaptiveScheduler(config: AdaptiveSchedulerConfig(baseInterval: 300, noChangeBackoff: [300, 600, 1200]))

        await scheduler.updateBaseInterval(seconds: 120)
        let first = await scheduler.nextDecision(idle: false, locked: false, thermal: .nominal)
        assertInterval(first, expected: 120)

        await scheduler.registerNoChange()
        let second = await scheduler.nextDecision(idle: false, locked: false, thermal: .nominal)
        assertInterval(second, expected: 240)

        await scheduler.registerNoChange()
        let third = await scheduler.nextDecision(idle: false, locked: false, thermal: .nominal)
        assertInterval(third, expected: 480)
    }

    private func assertInterval(_ decision: CaptureDecision, expected: TimeInterval) {
        guard case let .capture(interval, _) = decision else {
            XCTFail("Expected capture decision")
            return
        }
        XCTAssertEqual(interval, expected, accuracy: 0.01)
    }
}
