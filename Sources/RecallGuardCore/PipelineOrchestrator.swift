import CoreGraphics
import Foundation

public enum PipelineResult: Sendable {
    case stored(TimeSlice)
    case skipped(reason: String)
    case duplicateMerged(stageA: Bool, stageB: Bool)
}

public protocol SlicePersisting: Sendable {
    func upsertTimeSlice(_ slice: TimeSlice) throws
    func latestSlice() throws -> TimeSlice?
    func extendSlice(id: UUID, newEnd: Date) throws
}

public actor CapturePipeline {
    private let stateMachine: CaptureStateMachine
    private let captureEngine: PluggableCaptureEngine
    private let firewall: PrivacyFirewall
    private let maskingEngine: MaskingEngineProtocol
    private let ocr: OCRRecognizing
    private let secureFieldMasker: SecureFieldMasking?
    private let redactor: RedactionEngine
    private let keywordExtractor: KeywordExtractor
    private let dedup: DedupEngine
    private let store: SlicePersisting

    public init(
        stateMachine: CaptureStateMachine,
        captureEngine: PluggableCaptureEngine,
        firewall: PrivacyFirewall,
        maskingEngine: MaskingEngineProtocol,
        ocr: OCRRecognizing,
        secureFieldMasker: SecureFieldMasking? = nil,
        redactor: RedactionEngine,
        keywordExtractor: KeywordExtractor,
        dedup: DedupEngine,
        store: SlicePersisting
    ) {
        self.stateMachine = stateMachine
        self.captureEngine = captureEngine
        self.firewall = firewall
        self.maskingEngine = maskingEngine
        self.ocr = ocr
        self.secureFieldMasker = secureFieldMasker
        self.redactor = redactor
        self.keywordExtractor = keywordExtractor
        self.dedup = dedup
        self.store = store
    }

    public func runOnce(interval: TimeInterval = 300, neverStorePhrases: [String] = [], ignoreState: Bool = false) async -> PipelineResult {
        let state = await stateMachine.state
        guard ignoreState || state == .on else {
            return .skipped(reason: "capture_not_on")
        }

        do {
            let frame = try await captureEngine.captureOnce()

            let preset = await firewall.currentPreset()
            let privacyInput = PrivacyEvaluationInput(
                context: frame.context,
                preset: preset,
                neverStorePhrases: neverStorePhrases
            )
            let privacyEval = await firewall.evaluate(privacyInput)

            if privacyEval.shouldSkip {
                return .skipped(reason: privacyEval.privacyFlags.joined(separator: ","))
            }

            let stageA = await dedup.analyzeFrame(image: frame.cgImage)
            if stageA.isDuplicate, let latest = try store.latestSlice() {
                try store.extendSlice(id: latest.id, newEnd: frame.timestamp)
                return .duplicateMerged(stageA: true, stageB: false)
            }

            guard let baseImage = frame.cgImage else {
                return .skipped(reason: "no_image")
            }

            var maskZones = privacyEval.maskZones
            var preOCRFlags = privacyEval.privacyFlags
            if let secureFieldMasker {
                switch secureFieldMasker.detectSecureFieldMask(
                    displayID: frame.context.source.displayID,
                    imageSize: CGSize(width: baseImage.width, height: baseImage.height)
                ) {
                case let .mask(zone):
                    maskZones.append(zone)
                    preOCRFlags.append("masked_secure_field")
                case .unavailable:
                    if preset == .strict {
                        return .skipped(reason: "secure_field_mask_unavailable")
                    }
                case .none:
                    break
                }
            }

            let imageForOCR = maskingEngine.applyMask(zones: maskZones, to: baseImage) ?? baseImage
            let ocrResult = try await ocr.recognize(image: imageForOCR, languageHints: ["en-US"])

            // Mandatory: redaction happens before any persistence.
            let redacted = redactor.redact(text: ocrResult.joinedText, extraNeverStorePhrases: privacyEval.additionalRedactionTokens)
            if redacted.shouldSkip {
                return .skipped(reason: "never_store_phrase")
            }

            let keywords = keywordExtractor.extractKeywords(from: redacted.text)
            let previous = try store.latestSlice()
            let stageB = await dedup.analyzeText(previous: previous?.textRedacted ?? "", current: redacted.text)

            if stageB.isDuplicate, let previous {
                try store.extendSlice(id: previous.id, newEnd: frame.timestamp)
                return .duplicateMerged(stageA: false, stageB: true)
            }

            var flags = preOCRFlags
            flags.append(contentsOf: redacted.privacyFlags)
            flags = flags.uniqueLowercased()

            let slice = TimeSlice(
                tsStart: frame.timestamp,
                tsEnd: frame.timestamp,
                source: frame.context.source,
                frontApp: frame.context.frontApp,
                window: frame.context.window,
                capture: CaptureMetadata(intervalSeconds: interval, adaptiveReasons: []),
                ocr: OCRMetadata(languageHints: ["en-US"], confidenceAverage: ocrResult.confidenceAverage),
                textBlocks: ocrResult.blocks,
                textRedacted: redacted.text,
                keywords: keywords,
                privacyFlags: flags,
                ruleTrace: privacyEval.trace,
                dedup: DedupMetadata(stageAHash: stageA.hash, stageADistance: stageA.distance, stageBSimilarity: stageB.similarity, mergedIntoSliceID: nil),
                sensitivityScore: sensitivity(flags: flags),
                retentionClass: flags.contains(where: { $0.contains("otp") || $0.contains("credit") || $0.contains("ssn") }) ? .sensitiveShort : .normal,
                deleteAfter: nil
            )

            try store.upsertTimeSlice(slice)
            return .stored(slice)
        } catch {
            return .skipped(reason: "pipeline_error:\(error)")
        }
    }

    private func sensitivity(flags: [String]) -> Int {
        if flags.contains(where: { $0.contains("ssn") || $0.contains("credit") }) {
            return 95
        }
        if flags.contains(where: { $0.contains("otp") || $0.contains("api") }) {
            return 85
        }
        return 25
    }
}
