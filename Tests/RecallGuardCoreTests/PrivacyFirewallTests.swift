import XCTest
@testable import RecallGuardCore

final class PrivacyFirewallTests: XCTestCase {
    func testStrictPresetBlocksSensitiveApp() async {
        let firewall = PrivacyFirewall(preset: .strict)
        let context = CaptureContext(
            source: SliceSource(displayID: 1),
            frontApp: FrontAppMetadata(bundleID: "com.1password.1password", name: "1Password", pid: 1),
            window: WindowMetadata(title: "Vault")
        )

        let result = await firewall.evaluate(
            PrivacyEvaluationInput(context: context, preset: .strict, neverStorePhrases: [])
        )

        XCTAssertTrue(result.shouldSkip)
        XCTAssertTrue(result.trace.contains { $0.action == RuleAction.skip.rawValue })
    }

    func testOpenPresetAllowsCapture() async {
        let firewall = PrivacyFirewall(preset: .open)
        let context = CaptureContext(
            source: SliceSource(displayID: 1),
            frontApp: FrontAppMetadata(bundleID: "com.apple.TextEdit", name: "TextEdit", pid: 1),
            window: WindowMetadata(title: "Draft")
        )

        let result = await firewall.evaluate(
            PrivacyEvaluationInput(context: context, preset: .open, neverStorePhrases: [])
        )

        XCTAssertFalse(result.shouldSkip)
    }
}
