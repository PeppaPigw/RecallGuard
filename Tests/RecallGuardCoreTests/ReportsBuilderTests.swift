import Foundation
import XCTest
@testable import RecallGuardCore

final class ReportsBuilderTests: XCTestCase {
    func testBuildReportsByPeriodIncludesDailyWeeklyMonthlyBuckets() async {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!

        let slices = [
            makeSlice(
                start: makeDate(year: 2026, month: 1, day: 3, hour: 9, minute: 0, calendar: calendar),
                durationMinutes: 25,
                appName: "Xcode",
                bundleID: "com.apple.dt.Xcode",
                windowTitle: "RecallGuardApp.swift",
                keywords: ["swift", "ui", "app"]
            ),
            makeSlice(
                start: makeDate(year: 2026, month: 1, day: 3, hour: 13, minute: 0, calendar: calendar),
                durationMinutes: 15,
                appName: "Xcode",
                bundleID: "com.apple.dt.Xcode",
                windowTitle: "CaptureServices.swift",
                keywords: ["swift", "capture", "ocr"]
            ),
            makeSlice(
                start: makeDate(year: 2026, month: 1, day: 10, hour: 10, minute: 0, calendar: calendar),
                durationMinutes: 30,
                appName: "Safari",
                bundleID: "com.apple.Safari",
                windowTitle: "Docs",
                keywords: ["read", "research", "privacy"]
            ),
            makeSlice(
                start: makeDate(year: 2026, month: 2, day: 8, hour: 11, minute: 0, calendar: calendar),
                durationMinutes: 45,
                appName: "Terminal",
                bundleID: "com.apple.Terminal",
                windowTitle: "swift test",
                keywords: ["test", "swift", "debug"]
            ),
        ]

        let builder = ReportsBuilder(calendar: calendar)
        let reports = await builder.buildReportsByPeriod(slices: slices)

        XCTAssertEqual(reports[.daily]?.count, 3)
        XCTAssertEqual(reports[.monthly]?.count, 2)
        XCTAssertGreaterThanOrEqual(reports[.weekly]?.count ?? 0, 2)

        let latestMonthly = reports[.monthly]?.first
        XCTAssertNotNil(latestMonthly)
        XCTAssertEqual(latestMonthly?.period, .monthly)
        XCTAssertEqual(latestMonthly?.sliceCount, 1)
        XCTAssertEqual(latestMonthly?.topApps.first, "Terminal")
    }

    func testLatestReportReturnsNewestByPeriod() async {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!

        let early = makeSlice(
            start: makeDate(year: 2026, month: 1, day: 2, hour: 9, minute: 0, calendar: calendar),
            durationMinutes: 10,
            appName: "Notes",
            bundleID: "com.apple.Notes",
            windowTitle: "Plan",
            keywords: ["plan"]
        )
        let latest = makeSlice(
            start: makeDate(year: 2026, month: 1, day: 8, hour: 9, minute: 0, calendar: calendar),
            durationMinutes: 20,
            appName: "Xcode",
            bundleID: "com.apple.dt.Xcode",
            windowTitle: "Main.swift",
            keywords: ["swift", "build"]
        )

        let builder = ReportsBuilder(calendar: calendar)
        let report = await builder.latestReport(for: .daily, slices: [early, latest])

        XCTAssertNotNil(report)
        XCTAssertEqual(report?.period, .daily)
        XCTAssertEqual(report?.topApps.first, "Xcode")
        XCTAssertTrue(report?.id.contains("daily-2026-01-08") == true)
    }

    private func makeSlice(
        start: Date,
        durationMinutes: Double,
        appName: String,
        bundleID: String,
        windowTitle: String,
        keywords: [String]
    ) -> TimeSlice {
        TimeSlice(
            tsStart: start,
            tsEnd: start.addingTimeInterval(durationMinutes * 60),
            source: SliceSource(displayID: 1),
            frontApp: FrontAppMetadata(bundleID: bundleID, name: appName, pid: 42),
            window: WindowMetadata(title: windowTitle, windowID: 5),
            capture: CaptureMetadata(intervalSeconds: 300, adaptiveReasons: []),
            ocr: OCRMetadata(languageHints: ["en-US"], confidenceAverage: 0.95),
            textBlocks: [TextBlock(kind: .line, text: "\(appName) \(windowTitle)", confidence: 0.95)],
            textRedacted: "\(appName) \(windowTitle)",
            keywords: keywords,
            privacyFlags: [],
            ruleTrace: [],
            dedup: DedupMetadata(),
            sensitivityScore: 20,
            retentionClass: .normal,
            deleteAfter: nil
        )
    }

    private func makeDate(year: Int, month: Int, day: Int, hour: Int, minute: Int, calendar: Calendar) -> Date {
        var components = DateComponents()
        components.calendar = calendar
        components.timeZone = calendar.timeZone
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        return calendar.date(from: components)!
    }
}
