import AppKit
import CoreGraphics
import Foundation

public struct StageADedupResult: Sendable {
    public var hash: String
    public var distance: Int
    public var isDuplicate: Bool

    public init(hash: String, distance: Int, isDuplicate: Bool) {
        self.hash = hash
        self.distance = distance
        self.isDuplicate = isDuplicate
    }
}

public struct StageBDedupResult: Sendable {
    public var similarity: Double
    public var isDuplicate: Bool

    public init(similarity: Double, isDuplicate: Bool) {
        self.similarity = similarity
        self.isDuplicate = isDuplicate
    }
}

public struct DedupThresholds: Sendable {
    public var stageAMaxDistance: Int
    public var stageBMinSimilarity: Double

    public init(stageAMaxDistance: Int = 8, stageBMinSimilarity: Double = 0.90) {
        self.stageAMaxDistance = stageAMaxDistance
        self.stageBMinSimilarity = stageBMinSimilarity
    }
}

public actor DedupEngine {
    private var thresholds: DedupThresholds
    private var lastHash: String?

    public init(thresholds: DedupThresholds = DedupThresholds()) {
        self.thresholds = thresholds
    }

    public func updateThresholds(_ thresholds: DedupThresholds) {
        self.thresholds = thresholds
    }

    public func analyzeFrame(image: CGImage?) -> StageADedupResult {
        guard let image else {
            return StageADedupResult(hash: "", distance: 0, isDuplicate: false)
        }

        let hash = Self.dHash(for: image)
        let distance: Int
        if let lastHash {
            distance = Self.hammingDistance(lastHash, hash)
        } else {
            distance = Int.max
        }

        let duplicate = distance != Int.max && distance <= thresholds.stageAMaxDistance
        self.lastHash = hash
        return StageADedupResult(hash: hash, distance: distance == Int.max ? 0 : distance, isDuplicate: duplicate)
    }

    public func analyzeText(previous: String, current: String) -> StageBDedupResult {
        let similarity = Self.jaccardSimilarity(previous, current)
        return StageBDedupResult(similarity: similarity, isDuplicate: similarity >= thresholds.stageBMinSimilarity)
    }

    private static func dHash(for image: CGImage) -> String {
        let width = 9
        let height = 8

        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return ""
        }

        context.interpolationQuality = .low
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        guard let data = context.data else {
            return ""
        }

        let pointer = data.bindMemory(to: UInt8.self, capacity: width * height)
        var bits = ""

        for row in 0 ..< height {
            for col in 0 ..< (width - 1) {
                let index = row * width + col
                let next = index + 1
                bits.append(pointer[index] > pointer[next] ? "1" : "0")
            }
        }

        return bits
    }

    private static func hammingDistance(_ lhs: String, _ rhs: String) -> Int {
        guard lhs.count == rhs.count else {
            return Int.max
        }

        return zip(lhs, rhs).reduce(0) { total, pair in
            total + (pair.0 == pair.1 ? 0 : 1)
        }
    }

    private static func jaccardSimilarity(_ lhs: String, _ rhs: String, shingleSize: Int = 3) -> Double {
        let left = shingles(lhs, size: shingleSize)
        let right = shingles(rhs, size: shingleSize)

        guard !(left.isEmpty && right.isEmpty) else {
            return 1.0
        }

        let intersection = left.intersection(right)
        let union = left.union(right)
        return union.isEmpty ? 0 : Double(intersection.count) / Double(union.count)
    }

    private static func shingles(_ text: String, size: Int) -> Set<String> {
        let normalized = text.lowercased().normalizedWhitespace()
        guard normalized.count >= size else {
            return normalized.isEmpty ? [] : [normalized]
        }

        let chars = Array(normalized)
        var output = Set<String>()
        for index in 0 ... (chars.count - size) {
            let shingle = String(chars[index ..< index + size])
            output.insert(shingle)
        }
        return output
    }
}

public actor Sessionizer {
    private let maxGap: TimeInterval

    public init(maxGap: TimeInterval = 900) {
        self.maxGap = maxGap
    }

    public func group(slices: [TimeSlice]) -> [Session] {
        let ordered = slices.sorted { $0.tsStart < $1.tsStart }
        var sessions: [Session] = []

        for slice in ordered {
            if let index = sessions.lastIndex(where: { candidate in
                guard candidate.appBundleID == slice.frontApp.bundleID else { return false }
                let gap = slice.tsStart.timeIntervalSince(candidate.tsEnd)
                if gap > maxGap { return false }
                let overlap = Set(candidate.tags).intersection(Set(slice.keywords))
                return !overlap.isEmpty || gap < maxGap / 2
            }) {
                sessions[index].tsEnd = max(sessions[index].tsEnd, slice.tsEnd)
                sessions[index].sliceIDs.append(slice.id)
                sessions[index].tags = Array(Set(sessions[index].tags).union(slice.keywords)).sorted()
                sessions[index].title = makeSessionTitle(appName: slice.frontApp.name, keywords: sessions[index].tags)
            } else {
                sessions.append(
                    Session(
                        tsStart: slice.tsStart,
                        tsEnd: slice.tsEnd,
                        appBundleID: slice.frontApp.bundleID,
                        title: makeSessionTitle(appName: slice.frontApp.name, keywords: slice.keywords),
                        sliceIDs: [slice.id],
                        tags: slice.keywords,
                        summary: nil
                    )
                )
            }
        }

        return sessions
    }

    public func makeSessionTitle(appName: String, keywords: [String]) -> String {
        let top = keywords.prefix(2).joined(separator: ", ")
        return top.isEmpty ? "\(appName): Activity" : "\(appName): \(top)"
    }
}
