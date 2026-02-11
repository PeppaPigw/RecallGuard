import Foundation
import XCTest
@testable import RecallGuardCore

final class ChatOrchestratorTests: XCTestCase {
    func testParsesLastTuesdayAfternoon() async {
        let orchestrator = ChatOrchestrator(searcher: EmptySearcher())
        let now = ISO8601.parse("2026-02-10T15:00:00Z")!

        let parsed = await orchestrator.parseQuery("what did I do last Tuesday afternoon", now: now)

        XCTAssertEqual(parsed.intent, .find)
        XCTAssertTrue(parsed.transparencyLabel.contains("Using time range:"))
        XCTAssertGreaterThan(parsed.range.end.timeIntervalSince(parsed.range.start), 0)
    }

    func testGuardrailWhenInsufficientEvidence() async {
        let orchestrator = ChatOrchestrator(searcher: EmptySearcher())
        let answer = await orchestrator.answer("summarize my work today", threshold: 1)

        XCTAssertTrue(answer.citations.isEmpty)
        XCTAssertTrue(answer.text.lowercased().contains("couldn't find enough"))
    }
}

private struct EmptySearcher: SliceSearcher {
    func search(filter: SliceSearchFilter) throws -> [TimeSlice] {
        []
    }
}
