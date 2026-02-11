import Foundation
import SQLite3
import RecallGuardCore

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public enum SQLiteStoreError: Error {
    case openFailed
    case prepareFailed(String)
    case stepFailed(String)
    case bindFailed
    case decodeFailed
}

public final class SQLiteStore: @unchecked Sendable, SlicePersisting, SliceSearcher, SliceIDLookup {
    private let dbPath: String
    private var db: OpaquePointer?
    private let crypto: RecordCrypto
    private let queue = DispatchQueue(label: "SQLiteStore")

    public init(databasePath: String, keyStore: MasterKeyManaging = KeychainMasterKeyStore()) throws {
        dbPath = databasePath
        let key = try keyStore.loadOrCreateKey()
        crypto = RecordCrypto(masterKey: key)
        try open()
        try configure()
        try migrate()
    }

    deinit {
        sqlite3_close(db)
    }

    public func upsertTimeSlice(_ slice: TimeSlice) throws {
        try queue.sync {
            try execute("BEGIN IMMEDIATE TRANSACTION;")

            let insert = """
            INSERT OR REPLACE INTO time_slices (
                id, ts_start, ts_end, display_id, space_id,
                front_bundle_id, front_name, front_pid,
                window_title, window_id,
                interval_s, adaptive_reason_json,
                ocr_lang_json, ocr_confidence_avg,
                text_redacted_enc, keywords_json,
                privacy_flags_json, rule_trace_json,
                dedup_stageA_hash, dedup_stageA_distance, dedup_stageB_similarity,
                merged_into_slice_id, sensitivity_score, retention_class, delete_after
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
            """

            let textCipher = try crypto.encryptString(slice.textRedacted)
            let ruleTraceJSON = try jsonString(slice.ruleTrace)

            try withStatement(insert) { statement in
                bindText(UUIDString(slice.id), at: 1, to: statement)
                bindText(ISO8601.string(from: slice.tsStart), at: 2, to: statement)
                bindText(ISO8601.string(from: slice.tsEnd), at: 3, to: statement)
                bindInt(Int64(slice.source.displayID), at: 4, to: statement)
                bindOptionalInt(slice.source.spaceID.map(Int64.init), at: 5, to: statement)
                bindText(slice.frontApp.bundleID, at: 6, to: statement)
                bindText(slice.frontApp.name, at: 7, to: statement)
                bindInt(Int64(slice.frontApp.pid), at: 8, to: statement)
                bindText(slice.window.title, at: 9, to: statement)
                bindOptionalInt(slice.window.windowID.map(Int64.init), at: 10, to: statement)
                bindDouble(slice.capture.intervalSeconds, at: 11, to: statement)
                bindText(try jsonString(slice.capture.adaptiveReasons), at: 12, to: statement)
                bindText(try jsonString(slice.ocr.languageHints), at: 13, to: statement)
                bindDouble(slice.ocr.confidenceAverage, at: 14, to: statement)
                bindText(textCipher, at: 15, to: statement)
                bindText(try jsonString(slice.keywords), at: 16, to: statement)
                bindText(try jsonString(slice.privacyFlags), at: 17, to: statement)
                bindText(ruleTraceJSON, at: 18, to: statement)
                bindText(slice.dedup.stageAHash, at: 19, to: statement)
                bindInt(Int64(slice.dedup.stageADistance), at: 20, to: statement)
                bindDouble(slice.dedup.stageBSimilarity, at: 21, to: statement)
                bindOptionalText(slice.dedup.mergedIntoSliceID.map(UUIDString), at: 22, to: statement)
                bindInt(Int64(slice.sensitivityScore), at: 23, to: statement)
                bindText(slice.retentionClass.rawValue, at: 24, to: statement)
                bindOptionalText(slice.deleteAfter.map(ISO8601.string(from:)), at: 25, to: statement)
                try step(statement)
            }

            try execute("DELETE FROM text_blocks WHERE slice_id = '\(UUIDString(slice.id))';")
            let blockInsert = """
            INSERT INTO text_blocks (id, slice_id, kind, text_enc, bbox_json, confidence)
            VALUES (?, ?, ?, ?, ?, ?);
            """

            for block in slice.textBlocks {
                try withStatement(blockInsert) { statement in
                    bindText(UUIDString(block.id), at: 1, to: statement)
                    bindText(UUIDString(slice.id), at: 2, to: statement)
                    bindText(block.kind.rawValue, at: 3, to: statement)
                    bindText(try crypto.encryptString(block.text), at: 4, to: statement)
                    let bboxJSON: String?
                    if let bbox = block.bboxNorm {
                        bboxJSON = try jsonString(bbox)
                    } else {
                        bboxJSON = nil
                    }
                    bindOptionalText(bboxJSON, at: 5, to: statement)
                    bindDouble(block.confidence, at: 6, to: statement)
                    try step(statement)
                }
            }

            try withStatement("INSERT OR REPLACE INTO fts(entity_id, entity_type, content) VALUES (?, 'slice', ?);") { statement in
                bindText(UUIDString(slice.id), at: 1, to: statement)
                bindText(slice.textRedacted, at: 2, to: statement)
                try step(statement)
            }

            try execute("COMMIT;")
        }
    }

    public func latestSlice() throws -> TimeSlice? {
        try queue.sync {
            let query = "SELECT id FROM time_slices ORDER BY ts_end DESC LIMIT 1;"
            var latestID: UUID?
            try withStatement(query) { statement in
                if sqlite3_step(statement) == SQLITE_ROW,
                   let pointer = sqlite3_column_text(statement, 0),
                   let value = String(cString: pointer).trimmingCharacters(in: .whitespacesAndNewlines) as String?,
                   let uuid = UUID(uuidString: value) {
                    latestID = uuid
                }
            }

            guard let latestID else {
                return nil
            }
            return try loadSlice(id: latestID)
        }
    }

    public func extendSlice(id: UUID, newEnd: Date) throws {
        try queue.sync {
            try withStatement("UPDATE time_slices SET ts_end = ? WHERE id = ?;") { statement in
                bindText(ISO8601.string(from: newEnd), at: 1, to: statement)
                bindText(UUIDString(id), at: 2, to: statement)
                try step(statement)
            }
        }
    }

    public func search(filter: SliceSearchFilter) throws -> [TimeSlice] {
        try queue.sync {
            var sql = """
            SELECT DISTINCT ts.id
            FROM time_slices ts
            LEFT JOIN fts ON fts.entity_id = ts.id
            WHERE (fts.content MATCH ? OR ts.window_title LIKE ? OR ts.front_name LIKE ?)
            """
            var params: [Any] = [
                filter.query.isEmpty ? "*" : filter.query,
                "%\(filter.query)%",
                "%\(filter.query)%",
            ]

            if let app = filter.appBundleID {
                sql += " AND ts.front_bundle_id = ?"
                params.append(app)
            }
            if let start = filter.startDate {
                sql += " AND ts.ts_start >= ?"
                params.append(ISO8601.string(from: start))
            }
            if let end = filter.endDate {
                sql += " AND ts.ts_end <= ?"
                params.append(ISO8601.string(from: end))
            }
            if let flag = filter.privacyFlag {
                sql += " AND ts.privacy_flags_json LIKE ?"
                params.append("%\(flag)%")
            }
            sql += " ORDER BY ts.ts_start DESC LIMIT 200;"

            var ids: [UUID] = []
            try withStatement(sql) { statement in
                try bindAll(params, to: statement)
                while sqlite3_step(statement) == SQLITE_ROW {
                    guard let pointer = sqlite3_column_text(statement, 0),
                          let id = UUID(uuidString: String(cString: pointer))
                    else {
                        continue
                    }
                    ids.append(id)
                }
            }

            return try loadSlicesUnlocked(ids: ids)
        }
    }

    public func slices(for ids: [UUID]) throws -> [TimeSlice] {
        try queue.sync {
            try loadSlicesUnlocked(ids: ids)
        }
    }

    public func allSlices() throws -> [TimeSlice] {
        try queue.sync {
            var ids: [UUID] = []
            try withStatement("SELECT id FROM time_slices ORDER BY ts_start ASC;") { statement in
                while sqlite3_step(statement) == SQLITE_ROW {
                    guard let pointer = sqlite3_column_text(statement, 0),
                          let id = UUID(uuidString: String(cString: pointer))
                    else { continue }
                    ids.append(id)
                }
            }
            return try loadSlicesUnlocked(ids: ids)
        }
    }

    public func upsertDailySummary(_ summary: DailySummary) throws {
        try queue.sync {
            try withStatement(
                """
                INSERT OR REPLACE INTO summaries_daily (
                    date_iso, narrative_md, summary_json, theme_tags_json, top_sessions_json
                ) VALUES (?, ?, ?, ?, ?);
                """
            ) { statement in
                bindText(summary.dateISO, at: 1, to: statement)
                bindText(summary.narrativeMarkdown, at: 2, to: statement)
                bindText(summary.summaryJSON, at: 3, to: statement)
                bindText(try jsonString(summary.themeTags), at: 4, to: statement)
                bindText(try jsonString(summary.topSessions.map(UUIDString)), at: 5, to: statement)
                try step(statement)
            }
        }
    }

    public func upsertWeeklySummary(_ summary: WeeklySummary) throws {
        try queue.sync {
            try withStatement(
                """
                INSERT OR REPLACE INTO summaries_weekly (
                    week_start_iso, narrative_md, summary_json, theme_tags_json, top_sessions_json
                ) VALUES (?, ?, ?, ?, ?);
                """
            ) { statement in
                bindText(summary.weekStartISO, at: 1, to: statement)
                bindText(summary.narrativeMarkdown, at: 2, to: statement)
                bindText(summary.summaryJSON, at: 3, to: statement)
                bindText(try jsonString(summary.themeTags), at: 4, to: statement)
                bindText(try jsonString(summary.topSessions.map(UUIDString)), at: 5, to: statement)
                try step(statement)
            }
        }
    }

    public func upsertMonthlySummary(_ summary: MonthlySummary) throws {
        try queue.sync {
            try withStatement(
                """
                INSERT OR REPLACE INTO summaries_monthly (
                    month_iso, narrative_md, summary_json, theme_tags_json, top_sessions_json
                ) VALUES (?, ?, ?, ?, ?);
                """
            ) { statement in
                bindText(summary.monthISO, at: 1, to: statement)
                bindText(summary.narrativeMarkdown, at: 2, to: statement)
                bindText(summary.summaryJSON, at: 3, to: statement)
                bindText(try jsonString(summary.themeTags), at: 4, to: statement)
                bindText(try jsonString(summary.topSessions.map(UUIDString)), at: 5, to: statement)
                try step(statement)
            }
        }
    }

    public func dailySummaries(limit: Int = 60) throws -> [DailySummary] {
        try queue.sync {
            var output: [DailySummary] = []
            try withStatement(
                """
                SELECT date_iso, narrative_md, summary_json, theme_tags_json, top_sessions_json
                FROM summaries_daily
                ORDER BY date_iso DESC
                LIMIT ?;
                """
            ) { statement in
                bindInt(Int64(max(1, limit)), at: 1, to: statement)
                while sqlite3_step(statement) == SQLITE_ROW {
                    let dateISO = columnText(statement, index: 0)
                    let narrative = columnText(statement, index: 1)
                    let summaryJSON = columnText(statement, index: 2)
                    let tags: [String] = (try? decodeJSON(columnText(statement, index: 3), as: [String].self)) ?? []
                    let topSessionIDs = decodeUUIDArray(columnText(statement, index: 4))
                    output.append(
                        DailySummary(
                            dateISO: dateISO,
                            narrativeMarkdown: narrative,
                            summaryJSON: summaryJSON,
                            themeTags: tags,
                            topSessions: topSessionIDs
                        )
                    )
                }
            }
            return output
        }
    }

    public func weeklySummaries(limit: Int = 60) throws -> [WeeklySummary] {
        try queue.sync {
            var output: [WeeklySummary] = []
            try withStatement(
                """
                SELECT week_start_iso, narrative_md, summary_json, theme_tags_json, top_sessions_json
                FROM summaries_weekly
                ORDER BY week_start_iso DESC
                LIMIT ?;
                """
            ) { statement in
                bindInt(Int64(max(1, limit)), at: 1, to: statement)
                while sqlite3_step(statement) == SQLITE_ROW {
                    let weekISO = columnText(statement, index: 0)
                    let narrative = columnText(statement, index: 1)
                    let summaryJSON = columnText(statement, index: 2)
                    let tags: [String] = (try? decodeJSON(columnText(statement, index: 3), as: [String].self)) ?? []
                    let topSessionIDs = decodeUUIDArray(columnText(statement, index: 4))
                    output.append(
                        WeeklySummary(
                            weekStartISO: weekISO,
                            narrativeMarkdown: narrative,
                            summaryJSON: summaryJSON,
                            themeTags: tags,
                            topSessions: topSessionIDs
                        )
                    )
                }
            }
            return output
        }
    }

    public func monthlySummaries(limit: Int = 60) throws -> [MonthlySummary] {
        try queue.sync {
            var output: [MonthlySummary] = []
            try withStatement(
                """
                SELECT month_iso, narrative_md, summary_json, theme_tags_json, top_sessions_json
                FROM summaries_monthly
                ORDER BY month_iso DESC
                LIMIT ?;
                """
            ) { statement in
                bindInt(Int64(max(1, limit)), at: 1, to: statement)
                while sqlite3_step(statement) == SQLITE_ROW {
                    let monthISO = columnText(statement, index: 0)
                    let narrative = columnText(statement, index: 1)
                    let summaryJSON = columnText(statement, index: 2)
                    let tags: [String] = (try? decodeJSON(columnText(statement, index: 3), as: [String].self)) ?? []
                    let topSessionIDs = decodeUUIDArray(columnText(statement, index: 4))
                    output.append(
                        MonthlySummary(
                            monthISO: monthISO,
                            narrativeMarkdown: narrative,
                            summaryJSON: summaryJSON,
                            themeTags: tags,
                            topSessions: topSessionIDs
                        )
                    )
                }
            }
            return output
        }
    }

    public func deleteSlices(olderThan cutoff: Date) throws {
        try queue.sync {
            try execute("BEGIN IMMEDIATE TRANSACTION;")

            let cutoffISO = ISO8601.string(from: cutoff)
            var ids: [String] = []

            try withStatement("SELECT id FROM time_slices WHERE ts_end < ?;") { statement in
                bindText(cutoffISO, at: 1, to: statement)
                while sqlite3_step(statement) == SQLITE_ROW {
                    guard let ptr = sqlite3_column_text(statement, 0) else { continue }
                    ids.append(String(cString: ptr))
                }
            }

            guard !ids.isEmpty else {
                try execute("COMMIT;")
                return
            }

            let quoted = ids.map { "'\($0)'" }.joined(separator: ",")
            try execute("DELETE FROM text_blocks WHERE slice_id IN (\(quoted));")
            try execute("DELETE FROM time_slices WHERE id IN (\(quoted));")
            try execute("DELETE FROM fts WHERE entity_id IN (\(quoted));")
            try execute("COMMIT;")
        }
    }

    public func wipeAll() throws {
        try queue.sync {
            try execute("DELETE FROM text_blocks;")
            try execute("DELETE FROM time_slices;")
            try execute("DELETE FROM sessions;")
            try execute("DELETE FROM summaries_daily;")
            try execute("DELETE FROM summaries_weekly;")
            try execute("DELETE FROM summaries_monthly;")
            try execute("DELETE FROM fts;")
        }
    }

    public func databaseFileURL() -> URL {
        URL(fileURLWithPath: dbPath)
    }

    private func loadSlice(id: UUID) throws -> TimeSlice? {
        let query = """
        SELECT
            id, ts_start, ts_end, display_id, space_id,
            front_bundle_id, front_name, front_pid,
            window_title, window_id,
            interval_s, adaptive_reason_json,
            ocr_lang_json, ocr_confidence_avg,
            text_redacted_enc, keywords_json,
            privacy_flags_json, rule_trace_json,
            dedup_stageA_hash, dedup_stageA_distance, dedup_stageB_similarity,
            merged_into_slice_id, sensitivity_score, retention_class, delete_after
        FROM time_slices WHERE id = ?;
        """

        var slice: TimeSlice?

        try withStatement(query) { statement in
            bindText(UUIDString(id), at: 1, to: statement)
            guard sqlite3_step(statement) == SQLITE_ROW else {
                return
            }

            let id = UUID(uuidString: columnText(statement, index: 0)) ?? UUID()
            let tsStart = ISO8601.parse(columnText(statement, index: 1)) ?? Date()
            let tsEnd = ISO8601.parse(columnText(statement, index: 2)) ?? tsStart
            let displayID = UInt32(columnInt(statement, index: 3))
            let spaceID = columnNullableInt(statement, index: 4).map(Int.init)
            let frontBundleID = columnText(statement, index: 5)
            let frontName = columnText(statement, index: 6)
            let frontPID = Int32(columnInt(statement, index: 7))
            let windowTitle = columnText(statement, index: 8)
            let windowID = columnNullableInt(statement, index: 9).map(UInt32.init)
            let interval = columnDouble(statement, index: 10)
            let adaptive: [String] = (try? decodeJSON(columnText(statement, index: 11), as: [String].self)) ?? []
            let ocrLang: [String] = (try? decodeJSON(columnText(statement, index: 12), as: [String].self)) ?? []
            let ocrConfidence = columnDouble(statement, index: 13)
            let textCipher = columnText(statement, index: 14)
            let textRedacted = (try? crypto.decryptString(textCipher)) ?? ""
            let keywords: [String] = (try? decodeJSON(columnText(statement, index: 15), as: [String].self)) ?? []
            let privacyFlags: [String] = (try? decodeJSON(columnText(statement, index: 16), as: [String].self)) ?? []
            let ruleTrace: [RuleTraceEntry] = (try? decodeJSON(columnText(statement, index: 17), as: [RuleTraceEntry].self)) ?? []
            let stageAHash = columnText(statement, index: 18)
            let stageADistance = Int(columnInt(statement, index: 19))
            let stageBSimilarity = columnDouble(statement, index: 20)
            let merged = UUID(uuidString: columnNullableText(statement, index: 21) ?? "")
            let sensitivity = Int(columnInt(statement, index: 22))
            let retention = RetentionClass(rawValue: columnText(statement, index: 23)) ?? .normal
            let deleteAfter = columnNullableText(statement, index: 24).flatMap(ISO8601.parse)

            let blocks = (try? loadTextBlocks(sliceID: id)) ?? []

            slice = TimeSlice(
                id: id,
                tsStart: tsStart,
                tsEnd: tsEnd,
                source: SliceSource(displayID: displayID, spaceID: spaceID),
                frontApp: FrontAppMetadata(bundleID: frontBundleID, name: frontName, pid: frontPID),
                window: WindowMetadata(title: windowTitle, windowID: windowID),
                capture: CaptureMetadata(intervalSeconds: interval, adaptiveReasons: adaptive),
                ocr: OCRMetadata(languageHints: ocrLang, confidenceAverage: ocrConfidence),
                textBlocks: blocks,
                textRedacted: textRedacted,
                keywords: keywords,
                privacyFlags: privacyFlags,
                ruleTrace: ruleTrace,
                dedup: DedupMetadata(stageAHash: stageAHash, stageADistance: stageADistance, stageBSimilarity: stageBSimilarity, mergedIntoSliceID: merged),
                sensitivityScore: sensitivity,
                retentionClass: retention,
                deleteAfter: deleteAfter
            )
        }

        return slice
    }

    private func loadTextBlocks(sliceID: UUID) throws -> [TextBlock] {
        let query = "SELECT id, kind, text_enc, bbox_json, confidence FROM text_blocks WHERE slice_id = ? ORDER BY rowid ASC;"
        var blocks: [TextBlock] = []

        try withStatement(query) { statement in
            bindText(UUIDString(sliceID), at: 1, to: statement)
            while sqlite3_step(statement) == SQLITE_ROW {
                let id = UUID(uuidString: columnText(statement, index: 0)) ?? UUID()
                let kind = TextBlockKind(rawValue: columnText(statement, index: 1)) ?? .line
                let text = (try? crypto.decryptString(columnText(statement, index: 2))) ?? ""
                let bboxJSON = columnNullableText(statement, index: 3)
                let bbox: BoundingBoxNormalized?
                if let bboxJSON {
                    bbox = try? decodeJSON(bboxJSON, as: BoundingBoxNormalized.self)
                } else {
                    bbox = nil
                }
                let confidence = columnDouble(statement, index: 4)

                blocks.append(TextBlock(id: id, kind: kind, text: text, bboxNorm: bbox, confidence: confidence))
            }
        }

        return blocks
    }

    private func loadSlicesUnlocked(ids: [UUID]) throws -> [TimeSlice] {
        try ids.compactMap { id in
            try loadSlice(id: id)
        }
    }

    private func open() throws {
        if sqlite3_open(dbPath, &db) != SQLITE_OK {
            throw SQLiteStoreError.openFailed
        }
    }

    private func configure() throws {
        try execute("PRAGMA foreign_keys = ON;")
        try execute("PRAGMA journal_mode = WAL;")
        try execute("PRAGMA synchronous = NORMAL;")
    }

    private func migrate() throws {
        try execute("CREATE TABLE IF NOT EXISTS schema_migrations (version INTEGER PRIMARY KEY);")
        let version = try currentSchemaVersion()

        if version < 1 {
            try execute("""
            CREATE TABLE IF NOT EXISTS time_slices (
                id TEXT PRIMARY KEY,
                ts_start TEXT NOT NULL,
                ts_end TEXT NOT NULL,
                display_id INTEGER NOT NULL,
                space_id INTEGER,
                front_bundle_id TEXT NOT NULL,
                front_name TEXT NOT NULL,
                front_pid INTEGER NOT NULL,
                window_title TEXT NOT NULL,
                window_id INTEGER,
                interval_s REAL NOT NULL,
                adaptive_reason_json TEXT NOT NULL,
                ocr_lang_json TEXT NOT NULL,
                ocr_confidence_avg REAL NOT NULL,
                text_redacted_enc TEXT NOT NULL,
                keywords_json TEXT NOT NULL,
                privacy_flags_json TEXT NOT NULL,
                rule_trace_json TEXT NOT NULL,
                dedup_stageA_hash TEXT NOT NULL,
                dedup_stageA_distance INTEGER NOT NULL,
                dedup_stageB_similarity REAL NOT NULL,
                merged_into_slice_id TEXT,
                sensitivity_score INTEGER NOT NULL,
                retention_class TEXT NOT NULL,
                delete_after TEXT
            );
            """)

            try execute("""
            CREATE TABLE IF NOT EXISTS text_blocks (
                id TEXT PRIMARY KEY,
                slice_id TEXT NOT NULL,
                kind TEXT NOT NULL,
                text_enc TEXT NOT NULL,
                bbox_json TEXT,
                confidence REAL NOT NULL,
                FOREIGN KEY(slice_id) REFERENCES time_slices(id) ON DELETE CASCADE
            );
            """)

            try execute("""
            CREATE TABLE IF NOT EXISTS sessions (
                id TEXT PRIMARY KEY,
                ts_start TEXT NOT NULL,
                ts_end TEXT NOT NULL,
                app_bundle_id TEXT NOT NULL,
                title TEXT NOT NULL,
                slice_ids_json TEXT NOT NULL,
                tags_json TEXT NOT NULL,
                summary_json TEXT
            );
            """)

            try execute("""
            CREATE TABLE IF NOT EXISTS summaries_daily (
                date_iso TEXT PRIMARY KEY,
                narrative_md TEXT NOT NULL,
                summary_json TEXT NOT NULL,
                theme_tags_json TEXT NOT NULL,
                top_sessions_json TEXT NOT NULL
            );
            """)

            try execute("""
            CREATE TABLE IF NOT EXISTS summaries_weekly (
                week_start_iso TEXT PRIMARY KEY,
                narrative_md TEXT NOT NULL,
                summary_json TEXT NOT NULL,
                theme_tags_json TEXT NOT NULL,
                top_sessions_json TEXT NOT NULL
            );
            """)

            try execute("""
            CREATE TABLE IF NOT EXISTS rules (
                id TEXT PRIMARY KEY,
                json TEXT NOT NULL
            );
            """)

            try execute("""
            CREATE TABLE IF NOT EXISTS mask_zones (
                id TEXT PRIMARY KEY,
                display_id INTEGER NOT NULL,
                x REAL NOT NULL,
                y REAL NOT NULL,
                width REAL NOT NULL,
                height REAL NOT NULL
            );
            """)

            try execute("CREATE VIRTUAL TABLE IF NOT EXISTS fts USING fts5(entity_id, entity_type, content);")
            try setSchemaVersion(1)
        }

        if version < 2 {
            try execute("""
            CREATE TABLE IF NOT EXISTS summaries_monthly (
                month_iso TEXT PRIMARY KEY,
                narrative_md TEXT NOT NULL,
                summary_json TEXT NOT NULL,
                theme_tags_json TEXT NOT NULL,
                top_sessions_json TEXT NOT NULL
            );
            """)
            try setSchemaVersion(2)
        }
    }

    private func currentSchemaVersion() throws -> Int {
        var version = 0
        try withStatement("SELECT MAX(version) FROM schema_migrations;") { statement in
            if sqlite3_step(statement) == SQLITE_ROW {
                version = Int(columnInt(statement, index: 0))
            }
        }
        return version
    }

    private func setSchemaVersion(_ version: Int) throws {
        try withStatement("INSERT OR REPLACE INTO schema_migrations(version) VALUES (?);") { statement in
            bindInt(Int64(version), at: 1, to: statement)
            try step(statement)
        }
    }

    private func execute(_ sql: String) throws {
        var error: UnsafeMutablePointer<Int8>?
        if sqlite3_exec(db, sql, nil, nil, &error) != SQLITE_OK {
            let message = error.map { String(cString: $0) } ?? "Unknown error"
            sqlite3_free(error)
            throw SQLiteStoreError.stepFailed(message)
        }
    }

    private func withStatement(_ sql: String, _ body: (OpaquePointer) throws -> Void) throws {
        var statement: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &statement, nil) != SQLITE_OK {
            throw SQLiteStoreError.prepareFailed(String(cString: sqlite3_errmsg(db)))
        }
        guard let statement else {
            throw SQLiteStoreError.prepareFailed("Statement is nil")
        }
        defer {
            sqlite3_finalize(statement)
        }
        try body(statement)
    }

    private func step(_ statement: OpaquePointer) throws {
        let result = sqlite3_step(statement)
        guard result == SQLITE_DONE || result == SQLITE_ROW else {
            throw SQLiteStoreError.stepFailed(String(cString: sqlite3_errmsg(db)))
        }
    }

    private func bindAll(_ params: [Any], to statement: OpaquePointer) throws {
        for (index, value) in params.enumerated() {
            let position = Int32(index + 1)
            if let value = value as? String {
                sqlite3_bind_text(statement, position, value, -1, SQLITE_TRANSIENT)
            } else if let value = value as? Double {
                sqlite3_bind_double(statement, position, value)
            } else if let value = value as? Int {
                sqlite3_bind_int64(statement, position, Int64(value))
            } else {
                throw SQLiteStoreError.bindFailed
            }
        }
    }

    private func bindText(_ value: String, at index: Int32, to statement: OpaquePointer) {
        sqlite3_bind_text(statement, index, value, -1, SQLITE_TRANSIENT)
    }

    private func bindOptionalText(_ value: String?, at index: Int32, to statement: OpaquePointer) {
        if let value {
            bindText(value, at: index, to: statement)
        } else {
            sqlite3_bind_null(statement, index)
        }
    }

    private func bindInt(_ value: Int64, at index: Int32, to statement: OpaquePointer) {
        sqlite3_bind_int64(statement, index, value)
    }

    private func bindOptionalInt(_ value: Int64?, at index: Int32, to statement: OpaquePointer) {
        if let value {
            bindInt(value, at: index, to: statement)
        } else {
            sqlite3_bind_null(statement, index)
        }
    }

    private func bindDouble(_ value: Double, at index: Int32, to statement: OpaquePointer) {
        sqlite3_bind_double(statement, index, value)
    }

    private func columnText(_ statement: OpaquePointer, index: Int32) -> String {
        guard let pointer = sqlite3_column_text(statement, index) else {
            return ""
        }
        return String(cString: pointer)
    }

    private func columnNullableText(_ statement: OpaquePointer, index: Int32) -> String? {
        guard sqlite3_column_type(statement, index) != SQLITE_NULL else {
            return nil
        }
        return columnText(statement, index: index)
    }

    private func columnInt(_ statement: OpaquePointer, index: Int32) -> Int64 {
        sqlite3_column_int64(statement, index)
    }

    private func columnNullableInt(_ statement: OpaquePointer, index: Int32) -> Int64? {
        guard sqlite3_column_type(statement, index) != SQLITE_NULL else {
            return nil
        }
        return sqlite3_column_int64(statement, index)
    }

    private func columnDouble(_ statement: OpaquePointer, index: Int32) -> Double {
        sqlite3_column_double(statement, index)
    }

    private func jsonString<T: Encodable>(_ value: T) throws -> String {
        let data = try JSONEncoder().encode(value)
        guard let string = String(data: data, encoding: .utf8) else {
            throw SQLiteStoreError.decodeFailed
        }
        return string
    }

    private func decodeJSON<T: Decodable>(_ json: String, as type: T.Type) throws -> T {
        guard let data = json.data(using: .utf8) else {
            throw SQLiteStoreError.decodeFailed
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func UUIDString(_ value: UUID) -> String {
        value.uuidString.lowercased()
    }

    private func decodeUUIDArray(_ json: String) -> [UUID] {
        if let strings = try? decodeJSON(json, as: [String].self) {
            return strings.compactMap(UUID.init(uuidString:))
        }
        if let uuids = try? decodeJSON(json, as: [UUID].self) {
            return uuids
        }
        return []
    }
}
