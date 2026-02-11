import Foundation
import RecallGuardCore

public struct SearchHit: Sendable {
    public var slice: TimeSlice
    public var score: Double
    public var snippet: String

    public init(slice: TimeSlice, score: Double, snippet: String) {
        self.slice = slice
        self.score = score
        self.snippet = snippet
    }
}

public extension SQLiteStore {
    func searchHits(filter: SliceSearchFilter) throws -> [SearchHit] {
        let slices = try search(filter: filter)

        return slices.map { slice in
            let content = slice.textRedacted
            let snippet = makeSnippet(content: content, query: filter.query)
            let score = score(content: content, query: filter.query)
            return SearchHit(slice: slice, score: score, snippet: snippet)
        }
        .sorted { $0.score > $1.score }
    }

    private func score(content: String, query: String) -> Double {
        guard !query.isEmpty else {
            return 0.1
        }
        let q = query.lowercased()
        let count = content.lowercased().components(separatedBy: q).count - 1
        return Double(max(count, 1))
    }

    private func makeSnippet(content: String, query: String) -> String {
        let normalized = content.normalizedWhitespace()
        guard !query.isEmpty else {
            return String(normalized.prefix(160))
        }

        let lower = normalized.lowercased()
        let q = query.lowercased()
        if let range = lower.range(of: q) {
            let start = normalized.distance(from: normalized.startIndex, to: range.lowerBound)
            let snippetStart = max(0, start - 60)
            let snippetEnd = min(normalized.count, start + q.count + 60)
            let from = normalized.index(normalized.startIndex, offsetBy: snippetStart)
            let to = normalized.index(normalized.startIndex, offsetBy: snippetEnd)
            return String(normalized[from ..< to])
        }

        return String(normalized.prefix(160))
    }
}
