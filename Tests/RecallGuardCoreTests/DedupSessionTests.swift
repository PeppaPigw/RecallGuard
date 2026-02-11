import Foundation
import XCTest
@testable import RecallGuardCore

final class DedupSessionTests: XCTestCase {
    func testStageBDedupSimilarityThreshold() async {
        let engine = DedupEngine(thresholds: DedupThresholds(stageAMaxDistance: 8, stageBMinSimilarity: 0.75))
        let result = await engine.analyzeText(previous: "write sprint plan for api", current: "write sprint plan for api docs")
        XCTAssertTrue(result.similarity >= 0.75)
        XCTAssertTrue(result.isDuplicate)
    }

    func testSessionizerProducesTitle() async {
        let now = Date()
        let slice = TimeSlice(
            tsStart: now,
            tsEnd: now.addingTimeInterval(30),
            source: SliceSource(displayID: 1),
            frontApp: FrontAppMetadata(bundleID: "com.apple.TextEdit", name: "TextEdit", pid: 1),
            window: WindowMetadata(title: "Doc"),
            capture: CaptureMetadata(intervalSeconds: 300),
            ocr: OCRMetadata(languageHints: ["en-US"], confidenceAverage: 0.9),
            textBlocks: [TextBlock(kind: .line, text: "plan sprint", confidence: 0.9)],
            textRedacted: "plan sprint",
            keywords: ["plan", "sprint"],
            privacyFlags: [],
            ruleTrace: [],
            dedup: DedupMetadata(),
            sensitivityScore: 10,
            retentionClass: .normal,
            deleteAfter: nil
        )

        let sessions = await Sessionizer().group(slices: [slice])
        XCTAssertEqual(sessions.count, 1)
        XCTAssertFalse(sessions[0].title.trimmingCharacters(in: .whitespaces).isEmpty)
    }
}
