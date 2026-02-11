import Foundation

public enum ChatIntent: String, Sendable {
    case find
    case summarize
    case explainPatterns
}

public struct ParsedQuery: Sendable {
    public var original: String
    public var normalizedQuery: String
    public var intent: ChatIntent
    public var range: DateInterval
    public var transparencyLabel: String

    public init(original: String, normalizedQuery: String, intent: ChatIntent, range: DateInterval, transparencyLabel: String) {
        self.original = original
        self.normalizedQuery = normalizedQuery
        self.intent = intent
        self.range = range
        self.transparencyLabel = transparencyLabel
    }
}

public struct ChatAnswer: Sendable {
    public var text: String
    public var citations: [Citation]
    public var transparencyLabel: String

    public init(text: String, citations: [Citation], transparencyLabel: String) {
        self.text = text
        self.citations = citations
        self.transparencyLabel = transparencyLabel
    }
}

public protocol SliceSearcher: Sendable {
    func search(filter: SliceSearchFilter) throws -> [TimeSlice]
}

public actor ChatOrchestrator {
    private let searcher: SliceSearcher

    public init(searcher: SliceSearcher) {
        self.searcher = searcher
    }

    public func parseQuery(_ query: String, now: Date = Date(), calendar: Calendar = .current) -> ParsedQuery {
        let lower = query.lowercased()
        let intent = detectIntent(lower)
        let range = parseTimeRange(lower, now: now, calendar: calendar)
        let transparency = "Using time range: \(ISO8601.string(from: range.start)) to \(ISO8601.string(from: range.end))"
        return ParsedQuery(
            original: query,
            normalizedQuery: query.normalizedWhitespace(),
            intent: intent,
            range: range,
            transparencyLabel: transparency
        )
    }

    public func answer(_ query: String, now: Date = Date(), threshold: Int = 1) async -> ChatAnswer {
        let parsed = parseQuery(query, now: now)

        let filter = SliceSearchFilter(
            query: parsed.normalizedQuery,
            startDate: parsed.range.start,
            endDate: parsed.range.end
        )

        let slices = (try? searcher.search(filter: filter)) ?? []

        guard slices.count >= threshold else {
            return ChatAnswer(
                text: "I couldn't find enough stored text to answer reliably. Try broadening the date range or using app filters.",
                citations: [],
                transparencyLabel: parsed.transparencyLabel
            )
        }

        let citations = slices.prefix(8).map { slice in
            Citation(
                entityID: slice.id,
                tsStart: slice.tsStart,
                tsEnd: slice.tsEnd,
                app: slice.frontApp.name,
                sessionTitle: slice.window.title
            )
        }

        let body: String
        switch parsed.intent {
        case .find:
            body = slices.prefix(5).map { "- \($0.window.title): \($0.textRedacted.prefix(120))" }.joined(separator: "\n")
        case .summarize:
            let snippets = slices.prefix(8).map(\.textRedacted).joined(separator: "\n")
            body = "Summary:\n\(snippets.prefix(700))"
        case .explainPatterns:
            let appCounts = Dictionary(grouping: slices, by: { $0.frontApp.name }).mapValues(\.count)
            body = appCounts.sorted { $0.value > $1.value }
                .map { "\($0.key): \($0.value) slices" }
                .joined(separator: "\n")
        }

        return ChatAnswer(text: body, citations: citations, transparencyLabel: parsed.transparencyLabel)
    }

    private func detectIntent(_ query: String) -> ChatIntent {
        if query.contains("pattern") || query.contains("trend") {
            return .explainPatterns
        }
        if query.contains("summary") || query.contains("summarize") {
            return .summarize
        }
        return .find
    }

    private func parseTimeRange(_ query: String, now: Date, calendar: Calendar) -> DateInterval {
        if query.contains("today") {
            let start = calendar.startOfDay(for: now)
            let end = calendar.date(byAdding: .day, value: 1, to: start) ?? now
            return DateInterval(start: start, end: end)
        }

        if query.contains("yesterday") {
            let todayStart = calendar.startOfDay(for: now)
            let start = calendar.date(byAdding: .day, value: -1, to: todayStart) ?? todayStart
            return DateInterval(start: start, end: todayStart)
        }

        if query.contains("last tuesday") {
            return weekdayInterval(weekday: 3, qualifier: query, now: now, calendar: calendar)
        }
        if query.contains("last monday") {
            return weekdayInterval(weekday: 2, qualifier: query, now: now, calendar: calendar)
        }
        if query.contains("last wednesday") {
            return weekdayInterval(weekday: 4, qualifier: query, now: now, calendar: calendar)
        }
        if query.contains("last thursday") {
            return weekdayInterval(weekday: 5, qualifier: query, now: now, calendar: calendar)
        }
        if query.contains("last friday") {
            return weekdayInterval(weekday: 6, qualifier: query, now: now, calendar: calendar)
        }
        if query.contains("last saturday") {
            return weekdayInterval(weekday: 7, qualifier: query, now: now, calendar: calendar)
        }
        if query.contains("last sunday") {
            return weekdayInterval(weekday: 1, qualifier: query, now: now, calendar: calendar)
        }

        let fallbackStart = calendar.date(byAdding: .day, value: -7, to: now) ?? now
        return DateInterval(start: fallbackStart, end: now)
    }

    private func weekdayInterval(weekday: Int, qualifier: String, now: Date, calendar: Calendar) -> DateInterval {
        var components = DateComponents()
        components.weekday = weekday
        guard let date = calendar.nextDate(after: now, matching: components, matchingPolicy: .nextTimePreservingSmallerComponents, direction: .backward) else {
            return DateInterval(start: now.addingTimeInterval(-86400), end: now)
        }

        let dayStart = calendar.startOfDay(for: date)
        let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86400)

        if qualifier.contains("morning") {
            return DateInterval(start: dayStart.addingTimeInterval(6 * 3600), end: dayStart.addingTimeInterval(12 * 3600))
        }
        if qualifier.contains("afternoon") {
            return DateInterval(start: dayStart.addingTimeInterval(12 * 3600), end: dayStart.addingTimeInterval(18 * 3600))
        }
        if qualifier.contains("evening") {
            return DateInterval(start: dayStart.addingTimeInterval(18 * 3600), end: dayEnd)
        }

        return DateInterval(start: dayStart, end: dayEnd)
    }
}
