import Foundation
import RecallGuardCore

public struct ExportResult: Sendable {
    public var markdownFiles: [URL]
    public var jsonlFile: URL
    public var obsidianRoot: URL?
}

public struct Exporter {
    private let store: SQLiteStore
    private let sessionizer: Sessionizer

    public init(store: SQLiteStore, sessionizer: Sessionizer = Sessionizer()) {
        self.store = store
        self.sessionizer = sessionizer
    }

    public func export(to directory: URL, includeObsidian: Bool = false) async throws -> ExportResult {
        let slices = try store.allSlices().sorted { $0.tsStart < $1.tsStart }
        let sessions = await sessionizer.group(slices: slices)
        let groupedByDay = Dictionary(grouping: slices) { formatDayISO($0.tsStart) }

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        var markdownFiles: [URL] = []
        for date in groupedByDay.keys.sorted() {
            let daySlices = groupedByDay[date] ?? []
            let daySessions = sessions.filter { formatDayISO($0.tsStart) == date }
            let markdown = renderMarkdown(date: date, slices: daySlices, sessions: daySessions)
            let file = directory.appendingPathComponent("\(date).md")
            try markdown.data(using: .utf8)?.write(to: file, options: .atomic)
            markdownFiles.append(file)
        }

        let jsonl = directory.appendingPathComponent("export.jsonl")
        try writeJSONL(slices: slices, sessions: sessions, to: jsonl)

        let obsidianRoot: URL?
        if includeObsidian {
            let root = directory.appendingPathComponent("Obsidian")
            try exportObsidian(root: root, slices: slices, sessions: sessions)
            obsidianRoot = root
        } else {
            obsidianRoot = nil
        }

        return ExportResult(markdownFiles: markdownFiles, jsonlFile: jsonl, obsidianRoot: obsidianRoot)
    }

    private func renderMarkdown(date: String, slices: [TimeSlice], sessions: [Session]) -> String {
        let topTags = slices.flatMap(\.keywords).frequencyTop(limit: 8)
        let timeTotal = slices.reduce(0) { total, slice in
            total + slice.tsEnd.timeIntervalSince(slice.tsStart)
        }

        var lines: [String] = []
        lines.append("---")
        lines.append("date: \(date)")
        lines.append("top_tags: [\(topTags.joined(separator: ", "))]")
        lines.append("time_total_seconds: \(Int(timeTotal))")
        lines.append("---")
        lines.append("")
        lines.append("# Timeline")
        for slice in slices {
            lines.append("- \(formatTimeOnly(slice.tsStart)) \(slice.frontApp.name) :: \(slice.window.title)")
        }
        lines.append("")
        lines.append("# Sessions")
        for session in sessions {
            lines.append("- \(session.title)")
        }
        lines.append("")
        lines.append("# Highlights")
        for title in sessions.prefix(5).map(\.title) {
            lines.append("- \(title)")
        }
        lines.append("")
        lines.append("# Open Loops")
        for tag in topTags.prefix(5) {
            lines.append("- Review \(tag)")
        }
        return lines.joined(separator: "\n")
    }

    private func writeJSONL(slices: [TimeSlice], sessions: [Session], to file: URL) throws {
        var rows: [String] = []
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]

        for slice in slices {
            let payload = JSONLEnvelope(type: "slice", id: slice.id.uuidString.lowercased(), createdAtISO: ISO8601.string(from: slice.tsStart), body: try encodeAny(slice, encoder: encoder))
            rows.append(try encodeLine(payload, encoder: encoder))
        }

        for session in sessions {
            let payload = JSONLEnvelope(type: "session", id: session.id.uuidString.lowercased(), createdAtISO: ISO8601.string(from: session.tsStart), body: try encodeAny(session, encoder: encoder))
            rows.append(try encodeLine(payload, encoder: encoder))
        }

        let grouped = Dictionary(grouping: slices) { formatDayISO($0.tsStart) }
        for day in grouped.keys.sorted() {
            let payload = JSONLEnvelope(
                type: "day",
                id: day,
                createdAtISO: day + "T00:00:00Z",
                body: ["slice_count": AnyEncodable(grouped[day]?.count ?? 0)]
            )
            rows.append(try encodeLine(payload, encoder: encoder))
        }

        let output = rows.joined(separator: "\n") + "\n"
        try output.data(using: .utf8)?.write(to: file, options: .atomic)
    }

    private func exportObsidian(root: URL, slices: [TimeSlice], sessions: [Session]) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let slicesRoot = root.appendingPathComponent("Slices")
        let sessionsRoot = root.appendingPathComponent("Sessions")
        try FileManager.default.createDirectory(at: slicesRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sessionsRoot, withIntermediateDirectories: true)

        for slice in slices {
            let file = slicesRoot.appendingPathComponent("\(slice.id.uuidString.lowercased()).md")
            let content = "# Slice\n\nApp: \(slice.frontApp.name)\n\n\(slice.textRedacted)"
            try content.data(using: .utf8)?.write(to: file, options: .atomic)
        }

        for session in sessions {
            let backlinks = session.sliceIDs.map { "- [[Slices/\($0.uuidString.lowercased())]]" }.joined(separator: "\n")
            let content = "# \(session.title)\n\n## Slices\n\(backlinks)"
            let file = sessionsRoot.appendingPathComponent("\(session.id.uuidString.lowercased()).md")
            try content.data(using: .utf8)?.write(to: file, options: .atomic)
        }
    }

    private func encodeAny<T: Encodable>(_ value: T, encoder: JSONEncoder) throws -> [String: AnyEncodable] {
        let data = try encoder.encode(value)
        let object = try JSONSerialization.jsonObject(with: data)
        guard let dict = object as? [String: Any] else {
            return [:]
        }
        return dict.mapValues(AnyEncodable.init)
    }

    private func encodeLine(_ envelope: JSONLEnvelope, encoder: JSONEncoder) throws -> String {
        let data = try encoder.encode(envelope)
        return String(decoding: data, as: UTF8.self)
    }
}

private struct JSONLEnvelope: Encodable {
    var type: String
    var id: String
    var createdAtISO: String
    var body: [String: AnyEncodable]
}

private struct AnyEncodable: Encodable {
    private let encodeBlock: (Encoder) throws -> Void

    init(_ value: Any) {
        switch value {
        case let string as String:
            encodeBlock = { containerEncoder in
                var container = containerEncoder.singleValueContainer()
                try container.encode(string)
            }
        case let int as Int:
            encodeBlock = { containerEncoder in
                var container = containerEncoder.singleValueContainer()
                try container.encode(int)
            }
        case let double as Double:
            encodeBlock = { containerEncoder in
                var container = containerEncoder.singleValueContainer()
                try container.encode(double)
            }
        case let bool as Bool:
            encodeBlock = { containerEncoder in
                var container = containerEncoder.singleValueContainer()
                try container.encode(bool)
            }
        case let array as [Any]:
            let wrapped = array.map(AnyEncodable.init)
            encodeBlock = { containerEncoder in
                var container = containerEncoder.unkeyedContainer()
                for value in wrapped {
                    try container.encode(value)
                }
            }
        case let dict as [String: Any]:
            let wrapped = dict.mapValues(AnyEncodable.init)
            encodeBlock = { containerEncoder in
                var container = containerEncoder.container(keyedBy: DynamicCodingKeys.self)
                for (key, value) in wrapped {
                    try container.encode(value, forKey: DynamicCodingKeys(stringValue: key)!)
                }
            }
        default:
            encodeBlock = { containerEncoder in
                var container = containerEncoder.singleValueContainer()
                try container.encode(String(describing: value))
            }
        }
    }

    func encode(to encoder: Encoder) throws {
        try encodeBlock(encoder)
    }
}

private struct DynamicCodingKeys: CodingKey {
    var stringValue: String
    init?(stringValue: String) { self.stringValue = stringValue }
    var intValue: Int?
    init?(intValue: Int) {
        self.stringValue = "\(intValue)"
        self.intValue = intValue
    }
}

private extension Array where Element == String {
    func frequencyTop(limit: Int) -> [String] {
        var map: [String: Int] = [:]
        for element in self {
            map[element, default: 0] += 1
        }
        return map
            .sorted { lhs, rhs in
                if lhs.value == rhs.value {
                    return lhs.key < rhs.key
                }
                return lhs.value > rhs.value
            }
            .prefix(limit)
            .map(\.key)
    }
}

private func formatDayISO(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = .current
    formatter.dateFormat = "yyyy-MM-dd"
    return formatter.string(from: date)
}

private func formatTimeOnly(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = .current
    formatter.dateFormat = "HH:mm"
    return formatter.string(from: date)
}
