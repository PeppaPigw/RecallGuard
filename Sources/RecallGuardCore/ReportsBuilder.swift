import Foundation

public enum ReportPeriod: String, Codable, CaseIterable, Hashable, Sendable {
    case daily
    case weekly
    case monthly
}

public struct ActivityReport: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var period: ReportPeriod
    public var title: String
    public var subtitle: String
    public var rangeStart: Date
    public var rangeEnd: Date
    public var narrativeMarkdown: String
    public var highlights: [String]
    public var topApps: [String]
    public var topKeywords: [String]
    public var sliceCount: Int
    public var sessionCount: Int
    public var activeSeconds: TimeInterval

    public init(
        id: String,
        period: ReportPeriod,
        title: String,
        subtitle: String,
        rangeStart: Date,
        rangeEnd: Date,
        narrativeMarkdown: String,
        highlights: [String],
        topApps: [String],
        topKeywords: [String],
        sliceCount: Int,
        sessionCount: Int,
        activeSeconds: TimeInterval
    ) {
        self.id = id
        self.period = period
        self.title = title
        self.subtitle = subtitle
        self.rangeStart = rangeStart
        self.rangeEnd = rangeEnd
        self.narrativeMarkdown = narrativeMarkdown
        self.highlights = highlights
        self.topApps = topApps
        self.topKeywords = topKeywords
        self.sliceCount = sliceCount
        self.sessionCount = sessionCount
        self.activeSeconds = activeSeconds
    }
}

public actor ReportsBuilder {
    private let sessionizer: Sessionizer
    private let calendar: Calendar
    private let locale: Locale

    public init(
        sessionizer: Sessionizer = Sessionizer(),
        calendar: Calendar = .current,
        locale: Locale = Locale(identifier: "en_US_POSIX")
    ) {
        self.sessionizer = sessionizer
        self.calendar = calendar
        self.locale = locale
    }

    public func buildReportsByPeriod(slices: [TimeSlice]) async -> [ReportPeriod: [ActivityReport]] {
        let ordered = slices.sorted { $0.tsStart < $1.tsStart }

        var output: [ReportPeriod: [ActivityReport]] = [:]
        for period in ReportPeriod.allCases {
            let buckets = bucketSlices(ordered, period: period)
            var reports: [ActivityReport] = []
            reports.reserveCapacity(buckets.count)
            for bucket in buckets {
                let report = await buildReport(period: period, bucketStart: bucket.start, slices: bucket.slices)
                reports.append(report)
            }
            output[period] = reports.sorted { $0.rangeStart > $1.rangeStart }
        }
        return output
    }

    public func latestReport(for period: ReportPeriod, slices: [TimeSlice]) async -> ActivityReport? {
        let all = await buildReportsByPeriod(slices: slices)
        return all[period]?.first
    }

    private func bucketSlices(_ slices: [TimeSlice], period: ReportPeriod) -> [ReportBucket] {
        var groups: [Date: [TimeSlice]] = [:]

        for slice in slices {
            let start = bucketStart(for: slice.tsStart, period: period)
            groups[start, default: []].append(slice)
        }

        return groups.map { ReportBucket(start: $0.key, slices: $0.value.sorted { $0.tsStart < $1.tsStart }) }
            .sorted { $0.start > $1.start }
    }

    private func buildReport(period: ReportPeriod, bucketStart: Date, slices: [TimeSlice]) async -> ActivityReport {
        let sessions = await sessionizer.group(slices: slices)
        let range = bucketRange(start: bucketStart, period: period, fallbackSlices: slices)
        let topApps = slices.map { $0.frontApp.name }.frequencyTop(limit: 5)
        let topKeywords = slices.flatMap(\.keywords).frequencyTop(limit: 8)
        let highlights = reportHighlights(sessions: sessions, slices: slices)
        let activeSeconds = slices.reduce(0) { total, slice in
            total + max(0, slice.tsEnd.timeIntervalSince(slice.tsStart))
        }

        let (title, subtitle) = titleAndSubtitle(for: period, range: range)
        let narrative = narrativeMarkdown(
            title: title,
            subtitle: subtitle,
            range: range,
            slices: slices,
            sessions: sessions,
            topApps: topApps,
            topKeywords: topKeywords,
            highlights: highlights,
            activeSeconds: activeSeconds
        )

        return ActivityReport(
            id: reportID(period: period, bucketStart: bucketStart),
            period: period,
            title: title,
            subtitle: subtitle,
            rangeStart: range.start,
            rangeEnd: range.end,
            narrativeMarkdown: narrative,
            highlights: highlights,
            topApps: topApps,
            topKeywords: topKeywords,
            sliceCount: slices.count,
            sessionCount: sessions.count,
            activeSeconds: activeSeconds
        )
    }

    private func titleAndSubtitle(for period: ReportPeriod, range: DateInterval) -> (String, String) {
        switch period {
        case .daily:
            return ("Daily Report", dayFormatter().string(from: range.start))
        case .weekly:
            let weekStart = dayFormatter().string(from: range.start)
            let weekEnd = dayFormatter().string(from: range.end.addingTimeInterval(-1))
            return ("Weekly Report", "\(weekStart) - \(weekEnd)")
        case .monthly:
            return ("Monthly Report", monthFormatter().string(from: range.start))
        }
    }

    private func narrativeMarkdown(
        title: String,
        subtitle: String,
        range: DateInterval,
        slices: [TimeSlice],
        sessions: [Session],
        topApps: [String],
        topKeywords: [String],
        highlights: [String],
        activeSeconds: TimeInterval
    ) -> String {
        var lines: [String] = []
        lines.append("# \(title)")
        lines.append("")
        lines.append("**Range:** \(dayTimeFormatter().string(from: range.start)) to \(dayTimeFormatter().string(from: range.end))")
        lines.append("**Slices:** \(slices.count)")
        lines.append("**Sessions:** \(sessions.count)")
        lines.append("**Active Time:** \(renderDuration(activeSeconds))")
        lines.append("")
        lines.append("## Top Apps")
        if topApps.isEmpty {
            lines.append("- No app activity recorded")
        } else {
            for app in topApps {
                lines.append("- \(app)")
            }
        }
        lines.append("")
        lines.append("## Top Themes")
        if topKeywords.isEmpty {
            lines.append("- No keywords extracted")
        } else {
            for keyword in topKeywords.prefix(8) {
                lines.append("- \(keyword)")
            }
        }
        lines.append("")
        lines.append("## Highlights")
        if highlights.isEmpty {
            lines.append("- No highlights available")
        } else {
            for item in highlights {
                lines.append("- \(item)")
            }
        }
        lines.append("")
        lines.append("_\(subtitle)_")
        return lines.joined(separator: "\n")
    }

    private func reportHighlights(sessions: [Session], slices: [TimeSlice]) -> [String] {
        if !sessions.isEmpty {
            return sessions.prefix(5).map(\.title)
        }

        let windowNames = slices
            .map { $0.window.title.normalizedWhitespace() }
            .filter { !$0.isEmpty && $0.lowercased() != "unknown" }
            .frequencyTop(limit: 5)
        return windowNames
    }

    private func bucketStart(for date: Date, period: ReportPeriod) -> Date {
        switch period {
        case .daily:
            return calendar.startOfDay(for: date)
        case .weekly:
            return calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
        case .monthly:
            return calendar.dateInterval(of: .month, for: date)?.start ?? calendar.startOfDay(for: date)
        }
    }

    private func bucketRange(start: Date, period: ReportPeriod, fallbackSlices: [TimeSlice]) -> DateInterval {
        switch period {
        case .daily:
            if let interval = calendar.dateInterval(of: .day, for: start) {
                return interval
            }
        case .weekly:
            if let interval = calendar.dateInterval(of: .weekOfYear, for: start) {
                return interval
            }
        case .monthly:
            if let interval = calendar.dateInterval(of: .month, for: start) {
                return interval
            }
        }

        let minStart = fallbackSlices.map(\.tsStart).min() ?? start
        let maxEnd = fallbackSlices.map(\.tsEnd).max() ?? minStart
        return DateInterval(start: minStart, end: max(maxEnd, minStart.addingTimeInterval(60)))
    }

    private func reportID(period: ReportPeriod, bucketStart: Date) -> String {
        switch period {
        case .daily:
            return "daily-\(dayISOFormatter().string(from: bucketStart))"
        case .weekly:
            return "weekly-\(weekISOFormatter().string(from: bucketStart))"
        case .monthly:
            return "monthly-\(monthISOFormatter().string(from: bucketStart))"
        }
    }

    private func renderDuration(_ seconds: TimeInterval) -> String {
        let totalMinutes = Int((seconds / 60).rounded())
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        if hours == 0 {
            return "\(minutes)m"
        }
        return "\(hours)h \(minutes)m"
    }

    private func dayFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }

    private func monthFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "LLLL yyyy"
        return formatter
    }

    private func dayTimeFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }

    private func dayISOFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }

    private func weekISOFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-'W'ww"
        return formatter
    }

    private func monthISOFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM"
        return formatter
    }
}

private struct ReportBucket: Sendable {
    var start: Date
    var slices: [TimeSlice]
}

private extension Array where Element == String {
    func frequencyTop(limit: Int) -> [String] {
        var counts: [String: Int] = [:]
        for element in self {
            let normalized = element.normalizedWhitespace()
            guard !normalized.isEmpty else { continue }
            counts[normalized, default: 0] += 1
        }
        return counts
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
