import Foundation
import SQLite3
import XCTest
@testable import RecallGuardCore
@testable import RecallGuardStorage

final class SQLiteStoreSummaryTests: XCTestCase {
    func testSummaryRoundTripDailyWeeklyMonthly() throws {
        let dbURL = temporaryDatabaseURL()
        let store = try SQLiteStore(databasePath: dbURL.path, keyStore: TestMasterKeyStore())

        let sharedSessionID = UUID()

        try store.upsertDailySummary(
            DailySummary(
                dateISO: "2026-02-09",
                narrativeMarkdown: "# Daily 2026-02-09",
                summaryJSON: #"{"period":"daily"}"#,
                themeTags: ["coding", "review"],
                topSessions: [sharedSessionID]
            )
        )
        try store.upsertDailySummary(
            DailySummary(
                dateISO: "2026-02-10",
                narrativeMarkdown: "# Daily 2026-02-10",
                summaryJSON: #"{"period":"daily","latest":true}"#,
                themeTags: ["planning"],
                topSessions: [UUID()]
            )
        )

        try store.upsertWeeklySummary(
            WeeklySummary(
                weekStartISO: "2026-W07",
                narrativeMarkdown: "# Weekly 2026-W07",
                summaryJSON: #"{"period":"weekly"}"#,
                themeTags: ["shipping", "stability"],
                topSessions: [sharedSessionID, UUID()]
            )
        )

        try store.upsertMonthlySummary(
            MonthlySummary(
                monthISO: "2026-02",
                narrativeMarkdown: "# Monthly 2026-02",
                summaryJSON: #"{"period":"monthly"}"#,
                themeTags: ["focus", "quality"],
                topSessions: [sharedSessionID]
            )
        )

        let dailies = try store.dailySummaries(limit: 10)
        XCTAssertEqual(dailies.count, 2)
        XCTAssertEqual(dailies.first?.dateISO, "2026-02-10")
        XCTAssertEqual(dailies.first?.themeTags, ["planning"])

        let weeklies = try store.weeklySummaries(limit: 10)
        XCTAssertEqual(weeklies.count, 1)
        XCTAssertEqual(weeklies.first?.weekStartISO, "2026-W07")
        XCTAssertEqual(weeklies.first?.topSessions.first, sharedSessionID)

        let monthlies = try store.monthlySummaries(limit: 10)
        XCTAssertEqual(monthlies.count, 1)
        XCTAssertEqual(monthlies.first?.monthISO, "2026-02")
        XCTAssertEqual(monthlies.first?.topSessions, [sharedSessionID])

        let limitedDailies = try store.dailySummaries(limit: 1)
        XCTAssertEqual(limitedDailies.count, 1)
        XCTAssertEqual(limitedDailies.first?.dateISO, "2026-02-10")
    }

    func testMigrationFromVersionOneAddsMonthlySummariesTable() throws {
        let dbURL = temporaryDatabaseURL()
        try createVersionOneDatabase(at: dbURL)

        let store = try SQLiteStore(databasePath: dbURL.path, keyStore: TestMasterKeyStore())

        try store.upsertMonthlySummary(
            MonthlySummary(
                monthISO: "2026-01",
                narrativeMarkdown: "# Monthly 2026-01",
                summaryJSON: #"{"period":"monthly"}"#,
                themeTags: ["migration"],
                topSessions: [UUID()]
            )
        )

        let monthlies = try store.monthlySummaries(limit: 5)
        XCTAssertEqual(monthlies.count, 1)
        XCTAssertEqual(monthlies.first?.monthISO, "2026-01")

        XCTAssertEqual(try readSchemaVersion(at: dbURL), 2)
        XCTAssertTrue(try tableExists("summaries_monthly", at: dbURL))
    }

    private func temporaryDatabaseURL() -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("RecallGuardTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root.appendingPathComponent("store.sqlite")
    }

    private func createVersionOneDatabase(at url: URL) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        guard let db else {
            XCTFail("Failed to open temporary SQLite DB")
            return
        }
        defer { sqlite3_close(db) }

        XCTAssertEqual(sqlite3_exec(db, "CREATE TABLE schema_migrations (version INTEGER PRIMARY KEY);", nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, "INSERT INTO schema_migrations(version) VALUES (1);", nil, nil, nil), SQLITE_OK)
    }

    private func readSchemaVersion(at url: URL) throws -> Int {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        guard let db else {
            XCTFail("Failed to open database for schema version check")
            return 0
        }
        defer { sqlite3_close(db) }

        var statement: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(db, "SELECT MAX(version) FROM schema_migrations;", -1, &statement, nil), SQLITE_OK)
        guard let statement else {
            XCTFail("Failed preparing schema version statement")
            return 0
        }
        defer { sqlite3_finalize(statement) }

        XCTAssertEqual(sqlite3_step(statement), SQLITE_ROW)
        return Int(sqlite3_column_int64(statement, 0))
    }

    private func tableExists(_ tableName: String, at url: URL) throws -> Bool {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        guard let db else {
            XCTFail("Failed to open database for table check")
            return false
        }
        defer { sqlite3_close(db) }

        var statement: OpaquePointer?
        let sql = "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = '\(tableName)' LIMIT 1;"
        XCTAssertEqual(sqlite3_prepare_v2(db, sql, -1, &statement, nil), SQLITE_OK)
        guard let statement else {
            XCTFail("Failed preparing table existence statement")
            return false
        }
        defer { sqlite3_finalize(statement) }

        return sqlite3_step(statement) == SQLITE_ROW
    }
}

private struct TestMasterKeyStore: MasterKeyManaging {
    func loadOrCreateKey() throws -> Data {
        Data(repeating: 0x42, count: 32)
    }

    func deleteKey() throws {}
}
