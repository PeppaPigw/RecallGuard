import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

public struct OCRResult: Sendable {
    public var blocks: [TextBlock]
    public var joinedText: String
    public var confidenceAverage: Double

    public init(blocks: [TextBlock], joinedText: String, confidenceAverage: Double) {
        self.blocks = blocks
        self.joinedText = joinedText
        self.confidenceAverage = confidenceAverage
    }
}

public enum OCRError: Error {
    case cancelled
    case unavailable
    case backendFailure(String)
}

public protocol OCRRecognizing: Sendable {
    func recognize(image: CGImage, languageHints: [String]) async throws -> OCRResult
}

public enum OCRBackendPreference: String, Codable, CaseIterable, Sendable {
    case auto
    case vision
    case paddleOCR
}

public actor OCRWorker: OCRRecognizing {
    private var isPaused = false
    private var preferredBackend: OCRBackendPreference

    public init(maxConcurrent: Int = 1, preferredBackend: OCRBackendPreference = .auto) {
        _ = maxConcurrent
        self.preferredBackend = preferredBackend
    }

    public func setPaused(_ paused: Bool) {
        isPaused = paused
    }

    public func updatePreferredBackend(_ backend: OCRBackendPreference) {
        preferredBackend = backend
    }

    public func currentPreferredBackend() -> OCRBackendPreference {
        preferredBackend
    }

    public func backendStatusSummary() -> String {
        switch preferredBackend {
        case .vision:
            return "Apple Vision OCR is active."
        case .auto:
            if let reason = paddleUnavailableReason() {
                return "Auto mode: PaddleOCR unavailable (\(reason)). Falling back to Apple Vision."
            }
            return "Auto mode: PaddleOCR bridge available. Vision fallback enabled."
        case .paddleOCR:
            if let reason = paddleUnavailableReason() {
                return "PaddleOCR selected but unavailable (\(reason))."
            }
            return "PaddleOCR bridge is active."
        }
    }

    public func recognize(image: CGImage, languageHints: [String] = []) async throws -> OCRResult {
        if isPaused {
            throw OCRError.cancelled
        }

        switch preferredBackend {
        case .vision:
            return try recognizeWithVision(image: image, languageHints: languageHints)
        case .paddleOCR:
            return try recognizeWithPaddle(image: image, languageHints: languageHints)
        case .auto:
            if let paddle = try? recognizeWithPaddle(image: image, languageHints: languageHints) {
                return paddle
            }
            return try recognizeWithVision(image: image, languageHints: languageHints)
        }
    }

    private func recognizeWithVision(image: CGImage, languageHints: [String]) throws -> OCRResult {
        let lines = try performVisionRequest(image: image, languageHints: languageHints)
        return makeResult(from: lines)
    }

    private func recognizeWithPaddle(image: CGImage, languageHints: [String]) throws -> OCRResult {
        guard let scriptPath = paddleBridgeScriptPath() else {
            throw OCRError.unavailable
        }

        let imageData = try pngData(from: image)
        let payload = PaddleBridgePayload(
            imageBase64: imageData.base64EncodedString(),
            languageHints: languageHints
        )
        let payloadData = try JSONEncoder().encode(payload)
        let output = try runPaddleBridge(scriptPath: scriptPath, payload: payloadData)

        let rawBlocks: [TextBlock] = output.blocks.compactMap { block in
            let text = block.text.normalizedWhitespace()
            guard !text.isEmpty else { return nil }
            return TextBlock(
                kind: .line,
                text: text,
                bboxNorm: block.bboxNorm,
                confidence: block.confidence
            )
        }

        let fallbackJoined: String? = output.joinedText.normalizedWhitespace().isEmpty ? nil : output.joinedText
        let result = makeResult(fromRawBlocks: rawBlocks, fallbackJoinedText: fallbackJoined, fallbackConfidence: output.confidenceAverage)
        guard !result.joinedText.isEmpty || !result.blocks.isEmpty else {
            throw OCRError.unavailable
        }

        return result
    }

    private func makeResult(from lines: [RecognizedLine]) -> OCRResult {
        let rawBlocks = lines.compactMap { line -> TextBlock? in
            let text = line.text.normalizedWhitespace()
            guard !text.isEmpty else {
                return nil
            }
            return TextBlock(kind: .line, text: text, bboxNorm: line.bbox, confidence: line.confidence)
        }
        return makeResult(fromRawBlocks: rawBlocks, fallbackJoinedText: nil, fallbackConfidence: nil)
    }

    private func makeResult(fromRawBlocks rawBlocks: [TextBlock], fallbackJoinedText: String?, fallbackConfidence: Double?) -> OCRResult {
        let filtered = rawBlocks.filter { !$0.text.normalizedWhitespace().isEmpty }
        guard !filtered.isEmpty || (fallbackJoinedText?.normalizedWhitespace().isEmpty == false) else {
            return OCRResult(blocks: [], joinedText: "", confidenceAverage: 0)
        }

        let reflowedLines = reflowLines(from: filtered)

        var paragraphs = joinLinesIntoParagraphs(reflowedLines)
        if paragraphs.isEmpty, let fallbackJoinedText {
            paragraphs = [normalizeText(fallbackJoinedText)]
        }
        if paragraphs.isEmpty {
            paragraphs = [normalizeText(filtered.map(\.text).joined(separator: "\n"))].filter { !$0.isEmpty }
        }

        let joined = normalizeText(paragraphs.joined(separator: "\n\n"))
        let avg: Double
        if !filtered.isEmpty {
            avg = filtered.map(\.confidence).reduce(0, +) / Double(filtered.count)
        } else {
            avg = max(0, fallbackConfidence ?? 0)
        }
        return OCRResult(blocks: reflowedLines, joinedText: joined, confidenceAverage: avg)
    }

    private func reflowLines(from blocks: [TextBlock]) -> [TextBlock] {
        var positioned: [(index: Int, block: TextBlock)] = []
        var loose: [(index: Int, block: TextBlock)] = []

        for (index, block) in blocks.enumerated() {
            if block.bboxNorm != nil {
                positioned.append((index, block))
            } else {
                loose.append((index, block))
            }
        }

        let sortedPositioned = positioned.sorted { lhs, rhs in
            guard let left = lhs.block.bboxNorm, let right = rhs.block.bboxNorm else {
                return lhs.index < rhs.index
            }

            let leftCenterY = left.y + (left.h * 0.5)
            let rightCenterY = right.y + (right.h * 0.5)
            if abs(leftCenterY - rightCenterY) > 0.02 {
                return leftCenterY > rightCenterY
            }
            if abs(left.x - right.x) > 0.008 {
                return left.x < right.x
            }
            return lhs.index < rhs.index
        }

        var rows: [[TextBlock]] = []
        var rowCenterYs: [Double] = []
        var rowHeights: [Double] = []

        for (_, block) in sortedPositioned {
            guard let bbox = block.bboxNorm else {
                continue
            }

            let centerY = bbox.y + (bbox.h * 0.5)
            let height = max(0.001, bbox.h)

            if let lastIndex = rows.indices.last {
                let threshold = max(rowHeights[lastIndex], height) * 0.7
                if abs(centerY - rowCenterYs[lastIndex]) <= threshold {
                    rows[lastIndex].append(block)
                    let count = Double(rows[lastIndex].count)
                    rowCenterYs[lastIndex] = ((rowCenterYs[lastIndex] * (count - 1)) + centerY) / count
                    rowHeights[lastIndex] = ((rowHeights[lastIndex] * (count - 1)) + height) / count
                    continue
                }
            }

            rows.append([block])
            rowCenterYs.append(centerY)
            rowHeights.append(height)
        }

        var lineBlocks: [TextBlock] = rows.compactMap { row in
            let ordered = row.sorted { lhs, rhs in
                let left = lhs.bboxNorm?.x ?? 0
                let right = rhs.bboxNorm?.x ?? 0
                if abs(left - right) > 0.002 {
                    return left < right
                }
                return lhs.id.uuidString < rhs.id.uuidString
            }
            let mergedText = mergeTokensIntoLine(ordered)
            guard !mergedText.isEmpty else {
                return nil
            }
            return TextBlock(
                kind: .line,
                text: mergedText,
                bboxNorm: unionBoundingBox(for: ordered),
                confidence: ordered.map(\.confidence).reduce(0, +) / Double(max(1, ordered.count))
            )
        }

        let looseBlocks = loose.compactMap { (_, block) -> TextBlock? in
            let text = block.text.normalizedWhitespace()
            guard !text.isEmpty else {
                return nil
            }
            return TextBlock(kind: .line, text: text, bboxNorm: nil, confidence: block.confidence)
        }

        lineBlocks.append(contentsOf: looseBlocks)
        return lineBlocks
    }

    private func mergeTokensIntoLine(_ tokens: [TextBlock]) -> String {
        var merged = ""
        var previousText = ""
        var previousRightEdge: Double?

        for token in tokens {
            let normalized = token.text.normalizedWhitespace()
            guard !normalized.isEmpty else {
                continue
            }

            if merged.isEmpty {
                merged = normalized
                previousText = normalized
                previousRightEdge = token.bboxNorm.map { $0.x + $0.w }
                continue
            }

            let currentLeft = token.bboxNorm?.x
            let gap: Double
            if let previousRightEdge, let currentLeft {
                gap = currentLeft - previousRightEdge
            } else {
                gap = 0.02
            }

            if shouldInsertSpace(previous: previousText, next: normalized, gap: gap) {
                merged += " "
            }
            merged += normalized
            previousText = normalized
            previousRightEdge = token.bboxNorm.map { $0.x + $0.w } ?? previousRightEdge
        }

        return merged.normalizedWhitespace()
    }

    private func shouldInsertSpace(previous: String, next: String, gap: Double) -> Bool {
        guard let previousLast = previous.last, let nextFirst = next.first else {
            return true
        }

        if previousLast == "-" {
            return false
        }

        if "([{\"'".contains(previousLast) {
            return false
        }

        if ".,;:!?%)]}\"'".contains(nextFirst) {
            return false
        }

        if isCJK(previousLast), isCJK(nextFirst) {
            return false
        }

        return gap > 0.003
    }

    private func isCJK(_ character: Character) -> Bool {
        character.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x4E00 ... 0x9FFF, // CJK Unified Ideographs
                 0x3400 ... 0x4DBF, // CJK Extension A
                 0x3040 ... 0x30FF, // Japanese Hiragana/Katakana
                 0xAC00 ... 0xD7AF: // Korean Hangul
                return true
            default:
                return false
            }
        }
    }

    private func unionBoundingBox(for tokens: [TextBlock]) -> BoundingBoxNormalized? {
        let boxes = tokens.compactMap(\.bboxNorm)
        guard !boxes.isEmpty else {
            return nil
        }

        let minX = boxes.map(\.x).min() ?? 0
        let minY = boxes.map(\.y).min() ?? 0
        let maxX = boxes.map { $0.x + $0.w }.max() ?? minX
        let maxY = boxes.map { $0.y + $0.h }.max() ?? minY

        return BoundingBoxNormalized(
            x: minX,
            y: minY,
            w: max(0, maxX - minX),
            h: max(0, maxY - minY)
        )
    }

    private func joinLinesIntoParagraphs(_ lines: [TextBlock]) -> [String] {
        let placed = lines.filter { $0.bboxNorm != nil }
        let loose = lines.filter { $0.bboxNorm == nil }.map(\.text).filter { !$0.isEmpty }

        guard !placed.isEmpty else {
            return loose
        }

        let sorted = placed.sorted { lhs, rhs in
            guard let left = lhs.bboxNorm, let right = rhs.bboxNorm else {
                return lhs.id.uuidString < rhs.id.uuidString
            }

            let leftTop = left.y + left.h
            let rightTop = right.y + right.h
            if abs(leftTop - rightTop) > 0.015 {
                return leftTop > rightTop
            }
            if abs(left.x - right.x) > 0.01 {
                return left.x < right.x
            }
            return lhs.id.uuidString < rhs.id.uuidString
        }

        var paragraphs: [String] = []
        var currentLines: [String] = []
        var previousBox: BoundingBoxNormalized?

        for line in sorted {
            let text = line.text.normalizedWhitespace()
            guard !text.isEmpty else {
                continue
            }

            let box = line.bboxNorm
            if let previousBox, let box {
                let currentTop = box.y + box.h
                let verticalGap = max(0, previousBox.y - currentTop)
                let referenceHeight = max(previousBox.h, box.h, 0.001)
                let indentShift = abs(box.x - previousBox.x)
                let paragraphBreak = verticalGap > referenceHeight * 0.9 || indentShift > 0.18
                if paragraphBreak, !currentLines.isEmpty {
                    paragraphs.append(currentLines.joined(separator: "\n"))
                    currentLines.removeAll(keepingCapacity: true)
                }
            }

            currentLines.append(text)
            previousBox = box
        }

        if !currentLines.isEmpty {
            paragraphs.append(currentLines.joined(separator: "\n"))
        }
        if !loose.isEmpty {
            paragraphs.append(loose.joined(separator: "\n"))
        }

        return paragraphs.map(normalizeText).filter { !$0.isEmpty }
    }

    private func performVisionRequest(image: CGImage, languageHints: [String]) throws -> [RecognizedLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = languageHints.isEmpty ? ["en-US"] : languageHints

        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try handler.perform([request])

        let observations = request.results ?? []
        return observations.compactMap { observation in
            guard let top = observation.topCandidates(1).first else {
                return nil
            }
            return RecognizedLine(
                text: top.string,
                confidence: Double(top.confidence),
                bbox: BoundingBoxNormalized(
                    x: observation.boundingBox.origin.x,
                    y: observation.boundingBox.origin.y,
                    w: observation.boundingBox.width,
                    h: observation.boundingBox.height
                )
            )
        }
    }

    private func normalizeText(_ input: String) -> String {
        let normalizedLines = input
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { String($0).normalizedWhitespace() }
            .filter { line in
                guard !line.isEmpty else { return false }
                let chromeTokens = ["file", "edit", "view", "window", "help"]
                let words = Set(line.lowercased().split(separator: " ").map(String.init))
                return chromeTokens.filter { words.contains($0) }.count < 3
            }

        return normalizedLines.joined(separator: "\n")
    }

    private func paddleBridgeScriptPath() -> String? {
        let fileManager = FileManager.default

        if let env = ProcessInfo.processInfo.environment["RECALLGUARD_PADDLE_OCR_BRIDGE"],
           !env.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           fileManager.isReadableFile(atPath: env)
        {
            return env
        }

        if let bundled = Bundle.main.path(forResource: "paddle_ocr_bridge", ofType: "py"),
           fileManager.isReadableFile(atPath: bundled)
        {
            return bundled
        }

        let cwdScript = fileManager.currentDirectoryPath + "/scripts/paddle_ocr_bridge.py"
        if fileManager.isReadableFile(atPath: cwdScript) {
            return cwdScript
        }

        return nil
    }

    private func paddleUnavailableReason() -> String? {
        guard let scriptPath = paddleBridgeScriptPath() else {
            return "bridge script not found"
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3", scriptPath, "--healthcheck"]

        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr

        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return "python3 unavailable (\(error.localizedDescription))"
        }

        guard process.terminationStatus == 0 else {
            let errorData = stderr.fileHandleForReading.readDataToEndOfFile()
            let message = String(data: errorData, encoding: .utf8)?.normalizedWhitespace() ?? "unknown error"
            return message.isEmpty ? "healthcheck failed" : message
        }

        return nil
    }

    private func runPaddleBridge(scriptPath: String, payload: Data) throws -> PaddleBridgeOutput {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3", scriptPath]

        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        try process.run()
        stdinPipe.fileHandleForWriting.write(payload)
        stdinPipe.fileHandleForWriting.closeFile()
        process.waitUntilExit()

        let outputData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        let errorData = stderrPipe.fileHandleForReading.readDataToEndOfFile()

        guard process.terminationStatus == 0 else {
            let message = String(data: errorData, encoding: .utf8)?.normalizedWhitespace() ?? "paddle bridge failed"
            throw OCRError.backendFailure(message)
        }

        do {
            return try JSONDecoder().decode(PaddleBridgeOutput.self, from: outputData)
        } catch {
            let raw = String(data: outputData, encoding: .utf8)?.prefix(240) ?? ""
            throw OCRError.backendFailure("invalid bridge output: \(raw)")
        }
    }

    private func pngData(from image: CGImage) throws -> Data {
        guard let mutableData = CFDataCreateMutable(nil, 0) else {
            throw OCRError.unavailable
        }
        guard let destination = CGImageDestinationCreateWithData(mutableData, UTType.png.identifier as CFString, 1, nil) else {
            throw OCRError.unavailable
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw OCRError.unavailable
        }
        return mutableData as Data
    }
}

private struct RecognizedLine {
    var text: String
    var confidence: Double
    var bbox: BoundingBoxNormalized
}

private struct PaddleBridgePayload: Encodable {
    var imageBase64: String
    var languageHints: [String]

    enum CodingKeys: String, CodingKey {
        case imageBase64 = "image_base64"
        case languageHints = "language_hints"
    }
}

private struct PaddleBridgeOutput: Decodable {
    var blocks: [PaddleBridgeBlock]
    var joinedText: String
    var confidenceAverage: Double

    enum CodingKeys: String, CodingKey {
        case blocks
        case joinedText = "joined_text"
        case confidenceAverage = "confidence_avg"
    }
}

private struct PaddleBridgeBlock: Decodable {
    var text: String
    var confidence: Double
    var bboxNorm: BoundingBoxNormalized?

    enum CodingKeys: String, CodingKey {
        case text
        case confidence
        case bboxNorm = "bbox_norm"
    }
}
