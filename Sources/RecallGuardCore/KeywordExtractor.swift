import Foundation

public struct KeywordExtractor: Sendable {
    private let stopwords: Set<String>

    public init(locale: Locale = .current) {
        if locale.language.languageCode?.identifier == "en" {
            stopwords = Self.englishStopwords
        } else {
            stopwords = Self.englishStopwords
        }
    }

    public func extractKeywords(from text: String, limit: Int = 12) -> [String] {
        let tokens = tokenize(text)
        guard !tokens.isEmpty else { return [] }

        var counts: [String: Int] = [:]
        for token in tokens where token.count >= 3 && !stopwords.contains(token) {
            counts[token, default: 0] += 1
        }

        let sorted = counts
            .sorted { lhs, rhs in
                if lhs.value == rhs.value {
                    return lhs.key < rhs.key
                }
                return lhs.value > rhs.value
            }
            .prefix(limit)
            .map(\.key)

        return sorted
    }

    private func tokenize(_ text: String) -> [String] {
        text
            .lowercased()
            .replacingOccurrences(of: "[^a-z0-9 ]", with: " ", options: .regularExpression)
            .split(separator: " ")
            .map(String.init)
    }

    private static let englishStopwords: Set<String> = [
        "a", "an", "the", "and", "or", "if", "to", "from", "for", "in", "on", "of", "at", "it", "is", "are", "was", "were", "be", "as", "with", "this", "that", "by", "not", "you", "we", "they", "he", "she", "i", "my", "our", "their", "your", "can", "will", "just", "about", "into", "than", "then", "there", "here", "what", "which", "when", "where", "how", "why", "who", "whom", "after", "before", "during", "while", "over", "under", "again", "new"
    ]
}
