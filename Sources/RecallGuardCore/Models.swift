import Foundation

public enum RetentionClass: String, Codable, CaseIterable, Sendable {
    case normal
    case sensitiveShort
    case keepForever
}

public enum PrivacyPreset: String, Codable, CaseIterable, Sendable {
    case strict
    case balanced
    case open
}

public enum CaptureMode: String, Codable, CaseIterable, Sendable {
    case streamThenSample
    case startStopPerCapture
}

public enum CaptureState: String, Codable, CaseIterable, Sendable {
    case off
    case on
    case paused
    case needsPermission
    case error
    case locked
}

public struct SliceSource: Codable, Hashable, Sendable {
    public var displayID: UInt32
    public var spaceID: Int?

    public init(displayID: UInt32, spaceID: Int? = nil) {
        self.displayID = displayID
        self.spaceID = spaceID
    }
}

public struct FrontAppMetadata: Codable, Hashable, Sendable {
    public var bundleID: String
    public var name: String
    public var pid: Int32

    public init(bundleID: String = "Unknown", name: String = "Unknown", pid: Int32 = -1) {
        self.bundleID = bundleID
        self.name = name
        self.pid = pid
    }
}

public struct WindowMetadata: Codable, Hashable, Sendable {
    public var title: String
    public var windowID: UInt32?

    public init(title: String = "Unknown", windowID: UInt32? = nil) {
        self.title = title
        self.windowID = windowID
    }
}

public struct CaptureMetadata: Codable, Hashable, Sendable {
    public var intervalSeconds: TimeInterval
    public var adaptiveReasons: [String]

    public init(intervalSeconds: TimeInterval, adaptiveReasons: [String] = []) {
        self.intervalSeconds = intervalSeconds
        self.adaptiveReasons = adaptiveReasons
    }
}

public struct OCRMetadata: Codable, Hashable, Sendable {
    public var languageHints: [String]
    public var confidenceAverage: Double

    public init(languageHints: [String] = [], confidenceAverage: Double = 0) {
        self.languageHints = languageHints
        self.confidenceAverage = confidenceAverage
    }
}

public struct DedupMetadata: Codable, Hashable, Sendable {
    public var stageAHash: String
    public var stageADistance: Int
    public var stageBSimilarity: Double
    public var mergedIntoSliceID: UUID?

    public init(stageAHash: String = "", stageADistance: Int = 0, stageBSimilarity: Double = 0, mergedIntoSliceID: UUID? = nil) {
        self.stageAHash = stageAHash
        self.stageADistance = stageADistance
        self.stageBSimilarity = stageBSimilarity
        self.mergedIntoSliceID = mergedIntoSliceID
    }
}

public enum TextBlockKind: String, Codable, CaseIterable, Sendable {
    case line
    case paragraph
    case headingGuess
}

public struct BoundingBoxNormalized: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var w: Double
    public var h: Double

    public init(x: Double, y: Double, w: Double, h: Double) {
        self.x = x
        self.y = y
        self.w = w
        self.h = h
    }
}

public struct TextBlock: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var kind: TextBlockKind
    public var text: String
    public var bboxNorm: BoundingBoxNormalized?
    public var confidence: Double

    public init(
        id: UUID = UUID(),
        kind: TextBlockKind,
        text: String,
        bboxNorm: BoundingBoxNormalized? = nil,
        confidence: Double
    ) {
        self.id = id
        self.kind = kind
        self.text = text
        self.bboxNorm = bboxNorm
        self.confidence = confidence
    }
}

public struct RuleTraceEntry: Codable, Hashable, Sendable {
    public var ruleID: String
    public var reason: String
    public var action: String

    public init(ruleID: String, reason: String, action: String) {
        self.ruleID = ruleID
        self.reason = reason
        self.action = action
    }
}

public struct TimeSlice: Codable, Identifiable, Sendable {
    public var id: UUID
    public var tsStart: Date
    public var tsEnd: Date
    public var source: SliceSource
    public var frontApp: FrontAppMetadata
    public var window: WindowMetadata
    public var capture: CaptureMetadata
    public var ocr: OCRMetadata
    public var textBlocks: [TextBlock]
    public var textRedacted: String
    public var keywords: [String]
    public var privacyFlags: [String]
    public var ruleTrace: [RuleTraceEntry]
    public var dedup: DedupMetadata
    public var sensitivityScore: Int
    public var retentionClass: RetentionClass
    public var deleteAfter: Date?

    public init(
        id: UUID = UUID(),
        tsStart: Date,
        tsEnd: Date,
        source: SliceSource,
        frontApp: FrontAppMetadata,
        window: WindowMetadata,
        capture: CaptureMetadata,
        ocr: OCRMetadata,
        textBlocks: [TextBlock],
        textRedacted: String,
        keywords: [String],
        privacyFlags: [String],
        ruleTrace: [RuleTraceEntry],
        dedup: DedupMetadata,
        sensitivityScore: Int,
        retentionClass: RetentionClass,
        deleteAfter: Date?
    ) {
        self.id = id
        self.tsStart = tsStart
        self.tsEnd = tsEnd
        self.source = source
        self.frontApp = frontApp
        self.window = window
        self.capture = capture
        self.ocr = ocr
        self.textBlocks = textBlocks
        self.textRedacted = textRedacted
        self.keywords = keywords
        self.privacyFlags = privacyFlags
        self.ruleTrace = ruleTrace
        self.dedup = dedup
        self.sensitivityScore = sensitivityScore
        self.retentionClass = retentionClass
        self.deleteAfter = deleteAfter
    }

    public static func empty(now: Date = Date()) -> TimeSlice {
        TimeSlice(
            tsStart: now,
            tsEnd: now,
            source: SliceSource(displayID: 0),
            frontApp: FrontAppMetadata(),
            window: WindowMetadata(),
            capture: CaptureMetadata(intervalSeconds: 300),
            ocr: OCRMetadata(),
            textBlocks: [],
            textRedacted: "",
            keywords: [],
            privacyFlags: [],
            ruleTrace: [],
            dedup: DedupMetadata(),
            sensitivityScore: 0,
            retentionClass: .normal,
            deleteAfter: nil
        )
    }
}

public struct SessionSummary: Codable, Hashable, Sendable {
    public var intent: String
    public var outputs: [String]
    public var openLoops: [String]

    public init(intent: String, outputs: [String], openLoops: [String]) {
        self.intent = intent
        self.outputs = outputs
        self.openLoops = openLoops
    }
}

public struct Session: Codable, Identifiable, Sendable {
    public var id: UUID
    public var tsStart: Date
    public var tsEnd: Date
    public var appBundleID: String
    public var title: String
    public var sliceIDs: [UUID]
    public var tags: [String]
    public var summary: SessionSummary?

    public init(
        id: UUID = UUID(),
        tsStart: Date,
        tsEnd: Date,
        appBundleID: String,
        title: String,
        sliceIDs: [UUID],
        tags: [String],
        summary: SessionSummary?
    ) {
        self.id = id
        self.tsStart = tsStart
        self.tsEnd = tsEnd
        self.appBundleID = appBundleID
        self.title = title
        self.sliceIDs = sliceIDs
        self.tags = tags
        self.summary = summary
    }
}

public struct DailySummary: Codable, Identifiable, Sendable {
    public var id: String { dateISO }
    public var dateISO: String
    public var narrativeMarkdown: String
    public var summaryJSON: String
    public var themeTags: [String]
    public var topSessions: [UUID]

    public init(
        dateISO: String,
        narrativeMarkdown: String,
        summaryJSON: String,
        themeTags: [String],
        topSessions: [UUID]
    ) {
        self.dateISO = dateISO
        self.narrativeMarkdown = narrativeMarkdown
        self.summaryJSON = summaryJSON
        self.themeTags = themeTags
        self.topSessions = topSessions
    }
}

public struct WeeklySummary: Codable, Identifiable, Sendable {
    public var id: String { weekStartISO }
    public var weekStartISO: String
    public var narrativeMarkdown: String
    public var summaryJSON: String
    public var themeTags: [String]
    public var topSessions: [UUID]

    public init(
        weekStartISO: String,
        narrativeMarkdown: String,
        summaryJSON: String,
        themeTags: [String],
        topSessions: [UUID]
    ) {
        self.weekStartISO = weekStartISO
        self.narrativeMarkdown = narrativeMarkdown
        self.summaryJSON = summaryJSON
        self.themeTags = themeTags
        self.topSessions = topSessions
    }
}

public struct MonthlySummary: Codable, Identifiable, Sendable {
    public var id: String { monthISO }
    public var monthISO: String
    public var narrativeMarkdown: String
    public var summaryJSON: String
    public var themeTags: [String]
    public var topSessions: [UUID]

    public init(
        monthISO: String,
        narrativeMarkdown: String,
        summaryJSON: String,
        themeTags: [String],
        topSessions: [UUID]
    ) {
        self.monthISO = monthISO
        self.narrativeMarkdown = narrativeMarkdown
        self.summaryJSON = summaryJSON
        self.themeTags = themeTags
        self.topSessions = topSessions
    }
}

public struct Citation: Codable, Hashable, Sendable {
    public var entityID: UUID
    public var tsStart: Date
    public var tsEnd: Date
    public var app: String
    public var sessionTitle: String

    public init(entityID: UUID, tsStart: Date, tsEnd: Date, app: String, sessionTitle: String) {
        self.entityID = entityID
        self.tsStart = tsStart
        self.tsEnd = tsEnd
        self.app = app
        self.sessionTitle = sessionTitle
    }
}

public struct SliceSearchFilter: Sendable {
    public var query: String
    public var appBundleID: String?
    public var startDate: Date?
    public var endDate: Date?
    public var privacyFlag: String?

    public init(query: String, appBundleID: String? = nil, startDate: Date? = nil, endDate: Date? = nil, privacyFlag: String? = nil) {
        self.query = query
        self.appBundleID = appBundleID
        self.startDate = startDate
        self.endDate = endDate
        self.privacyFlag = privacyFlag
    }
}
