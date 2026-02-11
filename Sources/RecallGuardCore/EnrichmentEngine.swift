import Foundation

public enum EnrichmentTrigger: String, Sendable {
    case idle
    case endOfDay
    case manual
}

public struct SliceSummaryOutput: Codable, Sendable {
    public var sliceID: UUID
    public var summary: String
    public var tags: [String]
}

public struct SessionSummaryOutput: Codable, Sendable {
    public var sessionID: UUID
    public var intent: String
    public var outputs: [String]
    public var openLoops: [String]
}

public struct DailySummaryOutput: Codable, Sendable {
    public var dateISO: String
    public var narrativeMarkdown: String
    public var highlights: [String]
    public var openLoops: [String]
}

public struct WeeklySummaryOutput: Codable, Sendable {
    public var weekStartISO: String
    public var themes: [String]
    public var timeAllocation: [String: Int]
    public var narrativeMarkdown: String
}

public struct EnrichmentBundle: Sendable {
    public var sliceOutputs: [SliceSummaryOutput]
    public var sessionOutputs: [SessionSummaryOutput]
    public var dailyOutput: DailySummaryOutput?
    public var weeklyOutput: WeeklySummaryOutput?
}

public enum EnrichmentError: Error {
    case invalidJSON
}

public actor EnrichmentEngine {
    public init() {}

    public func shouldRun(trigger: EnrichmentTrigger, userIdle: Bool) -> Bool {
        switch trigger {
        case .manual:
            return true
        case .idle, .endOfDay:
            return userIdle
        }
    }

    public func buildEnrichment(slices: [TimeSlice], sessions: [Session], now: Date = Date()) -> EnrichmentBundle {
        let sliceOutputs = slices.map { slice in
            let firstSentence = slice.textRedacted
                .split(separator: ".")
                .first
                .map(String.init)
            let summary = firstSentence?.normalizedWhitespace() ?? "No text captured"
            return SliceSummaryOutput(
                sliceID: slice.id,
                summary: summary,
                tags: Array(slice.keywords.prefix(6))
            )
        }

        let sessionOutputs = sessions.map { session in
            SessionSummaryOutput(
                sessionID: session.id,
                intent: session.tags.first ?? "General work",
                outputs: session.tags.prefix(3).map { "Worked on \($0)" },
                openLoops: session.tags.dropFirst(3).prefix(2).map { "Follow up on \($0)" }
            )
        }

        let dayISO = formatDayISO(now)
        let highlights = sessions.prefix(5).map(\.title)
        let openLoops = sessions.prefix(5).flatMap { $0.tags.prefix(1).map { "Review \($0)" } }
        let dailyOutput = DailySummaryOutput(
            dateISO: dayISO,
            narrativeMarkdown: Self.markdownDaily(dateISO: dayISO, sessions: sessions, highlights: highlights, openLoops: openLoops),
            highlights: highlights,
            openLoops: openLoops
        )

        let weekStart = formatWeekISO(now)
        let grouped = Dictionary(grouping: sessions, by: \Session.appBundleID).mapValues(\.count)
        let topThemes = sessions
            .flatMap(\.tags)
            .reduce(into: [String: Int]()) { counts, tag in
                counts[tag, default: 0] += 1
            }
            .sorted { $0.value > $1.value }
            .prefix(5)
            .map(\.key)

        let weeklyOutput = WeeklySummaryOutput(
            weekStartISO: weekStart,
            themes: topThemes,
            timeAllocation: grouped,
            narrativeMarkdown: "# Weekly Summary (\(weekStart))\n\nTop apps: \(grouped.keys.sorted().joined(separator: ", "))"
        )

        return EnrichmentBundle(
            sliceOutputs: sliceOutputs,
            sessionOutputs: sessionOutputs,
            dailyOutput: dailyOutput,
            weeklyOutput: weeklyOutput
        )
    }

    public func validateJSON<T: Decodable>(_ json: String, as type: T.Type) throws -> T {
        guard let data = json.data(using: .utf8) else {
            throw EnrichmentError.invalidJSON
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw EnrichmentError.invalidJSON
        }
    }

    private static func markdownDaily(dateISO: String, sessions: [Session], highlights: [String], openLoops: [String]) -> String {
        var lines: [String] = []
        lines.append("# \(dateISO)")
        lines.append("")
        lines.append("## Timeline")
        for session in sessions {
            lines.append("- \(formatTime(session.tsStart)) - \(session.title)")
        }
        lines.append("")
        lines.append("## Highlights")
        for line in highlights {
            lines.append("- \(line)")
        }
        lines.append("")
        lines.append("## Open Loops")
        for loop in openLoops {
            lines.append("- \(loop)")
        }
        return lines.joined(separator: "\n")
    }
}

private func formatDayISO(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = .current
    formatter.dateFormat = "yyyy-MM-dd"
    return formatter.string(from: date)
}

private func formatWeekISO(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = .current
    formatter.dateFormat = "yyyy-'W'ww"
    return formatter.string(from: date)
}

private func formatTime(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = .current
    formatter.dateFormat = "HH:mm"
    return formatter.string(from: date)
}
