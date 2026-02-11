import Foundation

public enum RedactionType: String, CaseIterable, Codable, Sendable {
    case otp
    case creditCard
    case ssn
    case apiKey
    case email
    case phone
    case neverStorePhrase
}

public struct RedactionTraceEntry: Codable, Hashable, Sendable {
    public var type: RedactionType
    public var rangeStart: Int
    public var rangeLength: Int
    public var reason: String

    public init(type: RedactionType, rangeStart: Int, rangeLength: Int, reason: String) {
        self.type = type
        self.rangeStart = rangeStart
        self.rangeLength = rangeLength
        self.reason = reason
    }
}

public struct RedactionResult: Sendable {
    public var text: String
    public var privacyFlags: [String]
    public var traces: [RedactionTraceEntry]
    public var shouldSkip: Bool

    public init(text: String, privacyFlags: [String], traces: [RedactionTraceEntry], shouldSkip: Bool) {
        self.text = text
        self.privacyFlags = privacyFlags
        self.traces = traces
        self.shouldSkip = shouldSkip
    }
}

public struct RedactionConfig: Sendable {
    public var hashEmailAndPhone: Bool
    public var skipSliceOnNeverStorePhrase: Bool

    public init(hashEmailAndPhone: Bool = false, skipSliceOnNeverStorePhrase: Bool = true) {
        self.hashEmailAndPhone = hashEmailAndPhone
        self.skipSliceOnNeverStorePhrase = skipSliceOnNeverStorePhrase
    }
}

public struct RedactionEngine: Sendable {
    private let config: RedactionConfig

    private let patterns: [(RedactionType, NSRegularExpression)] = [
        (.otp, try! NSRegularExpression(pattern: #"\b(?:\d{4,8}|\d{3}[ -]\d{3})\b"#)),
        (.creditCard, try! NSRegularExpression(pattern: #"\b(?:\d[ -]*?){13,19}\b"#)),
        (.ssn, try! NSRegularExpression(pattern: #"\b\d{3}-\d{2}-\d{4}\b"#)),
        (.apiKey, try! NSRegularExpression(pattern: #"\b(?:sk_[A-Za-z0-9]{20,}|AKIA[0-9A-Z]{16}|AIza[0-9A-Za-z\-_]{35})\b"#)),
        (.email, try! NSRegularExpression(pattern: #"\b[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}\b"#, options: [.caseInsensitive])),
        (.phone, try! NSRegularExpression(pattern: #"(?<!\w)(?:\+?\d{1,2}[ -]?)?(?:\(\d{3}\)|\d{3})[ -]?\d{3}[ -]?\d{4}(?!\w)"#)),
    ]

    public init(config: RedactionConfig = RedactionConfig()) {
        self.config = config
    }

    public func redact(text: String, extraNeverStorePhrases: [String] = []) -> RedactionResult {
        var mutable = text
        var replacements: [(range: NSRange, token: String)] = []
        var traces: [RedactionTraceEntry] = []
        var flags: [String] = []
        var shouldSkip = false

        let fullRange = NSRange(location: 0, length: (mutable as NSString).length)

        for (type, regex) in patterns {
            let matches = regex.matches(in: mutable, range: fullRange)
            for match in matches {
                guard match.range.location != NSNotFound else { continue }

                if type == .creditCard {
                    let candidate = (mutable as NSString).substring(with: match.range)
                    let digits = candidate.filter(\.isNumber)
                    if !isLikelyCreditCard(number: digits) {
                        continue
                    }
                }

                let token: String
                if config.hashEmailAndPhone && (type == .email || type == .phone) {
                    token = "[HASHED:\(type.rawValue.uppercased())]"
                } else {
                    token = "[REDACTED:\(type.rawValue.uppercased())]"
                }

                replacements.append((match.range, token))
                traces.append(
                    RedactionTraceEntry(
                        type: type,
                        rangeStart: match.range.location,
                        rangeLength: match.range.length,
                        reason: "Matched \(type.rawValue) detector"
                    )
                )
                flags.append("\(type.rawValue)_redacted")
            }
        }

        for phrase in extraNeverStorePhrases where !phrase.isEmpty {
            let escaped = NSRegularExpression.escapedPattern(for: phrase)
            guard let regex = try? NSRegularExpression(pattern: escaped, options: [.caseInsensitive]) else { continue }
            let matches = regex.matches(in: mutable, range: fullRange)
            for match in matches {
                replacements.append((match.range, "[REDACTED:USER_PHRASE]"))
                traces.append(
                    RedactionTraceEntry(
                        type: .neverStorePhrase,
                        rangeStart: match.range.location,
                        rangeLength: match.range.length,
                        reason: "Matched user never-store phrase"
                    )
                )
                flags.append("never_store_phrase_redacted")
                if config.skipSliceOnNeverStorePhrase {
                    shouldSkip = true
                }
            }
        }

        let sorted = replacements.sorted { lhs, rhs in lhs.range.location > rhs.range.location }
        for replacement in sorted {
            mutable = (mutable as NSString).replacingCharacters(in: replacement.range, with: replacement.token)
        }

        return RedactionResult(
            text: mutable,
            privacyFlags: flags.uniqueLowercased(),
            traces: traces,
            shouldSkip: shouldSkip
        )
    }

    private func isLikelyCreditCard(number: String) -> Bool {
        guard (13 ... 19).contains(number.count), number.allSatisfy(\.isNumber) else {
            return false
        }
        return luhnCheck(number)
    }

    private func luhnCheck(_ number: String) -> Bool {
        let digits = number.compactMap { Int(String($0)) }
        guard digits.count == number.count else {
            return false
        }

        let checksum = digits.reversed().enumerated().reduce(0) { total, pair in
            let (index, digit) = pair
            if index % 2 == 1 {
                let doubled = digit * 2
                return total + (doubled > 9 ? doubled - 9 : doubled)
            }
            return total + digit
        }

        return checksum % 10 == 0
    }
}
