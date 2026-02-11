import AppKit
import Foundation
import RecallGuardCore
import RecallGuardStorage

struct PrivacyPresetDescriptor: Identifiable, Sendable {
    var id: PrivacyPreset { preset }
    var preset: PrivacyPreset
    var title: String
    var summary: String
    var details: [String]
}

enum ChatMessageRole: String, Sendable {
    case user
    case assistant
}

struct ChatMessage: Identifiable, Sendable {
    var id = UUID()
    var role: ChatMessageRole
    var text: String
    var citations: [Citation]
    var transparencyLabel: String?
    var timestamp: Date

    init(
        role: ChatMessageRole,
        text: String,
        citations: [Citation] = [],
        transparencyLabel: String? = nil,
        timestamp: Date = Date()
    ) {
        self.role = role
        self.text = text
        self.citations = citations
        self.transparencyLabel = transparencyLabel
        self.timestamp = timestamp
    }
}

private struct ChatRAGPlan: Sendable {
    var intent: ChatIntent
    var retrievalQuery: String
    var range: DateInterval
    var explanation: String
}

private struct LLMChatPlanPayload: Decodable {
    var intent: String?
    var query: String?
    var startISO8601: String?
    var endISO8601: String?
    var reason: String?

    enum CodingKeys: String, CodingKey {
        case intent
        case query
        case startISO8601 = "start_iso8601"
        case endISO8601 = "end_iso8601"
        case reason
    }
}

private struct PersistedReportSummaryPayload: Encodable {
    var reportID: String
    var period: String
    var title: String
    var subtitle: String
    var rangeStartISO8601: String
    var rangeEndISO8601: String
    var highlights: [String]
    var topApps: [String]
    var topKeywords: [String]
    var sliceCount: Int
    var sessionCount: Int
    var activeSeconds: TimeInterval
}

private enum ResolvedChatProvider: Sendable {
    case none
    case external(config: ExternalProviderConfig, apiKey: String)
}

@MainActor
final class RecallGuardViewModel: ObservableObject {
    @Published var captureState: CaptureState = .off
    @Published var permissionState: ScreenRecordingPermissionState = .unknown
    @Published var showScreenPermissionPrompt = false
    @Published var screenPermissionPromptMessage = ""
    @Published var hasAcceptedPolicy = false
    @Published var privacyPreset: PrivacyPreset = .strict

    @Published var slices: [TimeSlice] = []
    @Published var searchText = ""
    @Published var appFilter = ""
    @Published var privacyFilter = ""
    @Published var selectedSlice: TimeSlice?
    @Published var lastPipelineMessage = "Idle"
    @Published var chatInput = ""
    @Published var chatMessages: [ChatMessage] = []
    @Published var isChatResponding = false
    @Published var chatStatus = "Ask about your recent work and timeline."

    @Published var panicLockEnabled = false
    @Published var neverStorePhrasesRaw = ""
    @Published var externalSendAllowed = false
    @Published var providerRouting: [ProviderTaskCategory: LLMProviderKind] = [
        .summarization: .none,
        .embeddings: .none,
        .chatAnswering: .none,
    ]

    @Published var captureIntervalMinutes: Double = 5
    @Published var availableDisplays: [DisplayTarget] = []
    @Published var selectedDisplayIDs: Set<UInt32> = [] // Empty means all screens.
    @Published var selectedReportPeriod: ReportPeriod = .daily
    @Published private(set) var reportsByPeriod: [ReportPeriod: [ActivityReport]] = [:]
    @Published private(set) var selectedReportIDs: [ReportPeriod: String] = [:]
    @Published private(set) var isRefreshingReports = false
    @Published private(set) var lastReportsRefreshAt: Date?

    @Published var stageAMaxDistance = 8.0
    @Published var stageBMinSimilarity = 0.90
    @Published var ocrBackend: OCRBackendPreference = .auto
    @Published var ocrBackendStatus = "Auto mode: fallback enabled"

    @Published var developerDebugModeEnabled = false
    @Published var isManualCaptureRunning = false
    @Published var manualCaptureProgress = 0.0
    @Published var manualCaptureStatus = "Idle"
    @Published var lastManualCaptureAt: Date?

    @Published var providerProfiles: [ExternalProviderConfig] = []
    @Published var selectedProviderID = ""
    @Published var providerNameDraft = ""
    @Published var providerBaseURLDraft = ""
    @Published var providerModelDraft = ""
    @Published var providerStyleDraft: ExternalProviderAPIStyle = .openAIResponses
    @Published var providerReasoningEffortDraft = "none"
    @Published var providerKeyInput = ""
    @Published var providerHasStoredKey = false
    @Published var providerConnectionStatus = "Not tested"
    @Published var isTestingProviderConnection = false

    var selectedProviderRequiresAPIKey: Bool {
        providerProfiles.first(where: { $0.id == selectedProviderID })?.requiresAPIKey ?? true
    }

    var selectedProviderIsOllamaAPI: Bool {
        selectedProviderID == "ollama-api"
    }

    var permissionGuidanceText: String {
        if isRunningFromAppBundle {
            return "If permission is not granted yet, open System Settings > Privacy & Security > Screen Recording and enable '\(permissionDisplayName)' (\(permissionBundleIdentifier))."
        }
        return "This process is not running as an .app bundle (likely launched with `swift run`). Build and launch `RecallGuard.app` first, then grant Screen Recording to that app."
    }

    let store: SQLiteStore
    private let consent: ConsentManager
    private let stateMachine: CaptureStateMachine
    private let firewall: PrivacyFirewall
    private let dedupEngine: DedupEngine
    private let pipeline: CapturePipeline
    private let scheduler: AdaptiveScheduler
    private let enrichmentJobs: EnrichmentJobScheduler
    private let activityMonitor: ActivityMonitoring
    private let retentionEngine: RetentionEngine
    private let keyStore: MasterKeyManaging
    private let apiKeyStore: APIKeyStoring
    private let captureService: DisplayImageCaptureService
    private let providerConnector: ExternalProviderConnector
    private let ocrWorker: OCRWorker
    private let chatOrchestrator: ChatOrchestrator
    private let reportsBuilder: ReportsBuilder

    private let defaults = UserDefaults.standard

    private var captureLoopTask: Task<Void, Never>?
    private var isRunningCaptureLoop = false
    private var wakeObserver: Any?

    private static let captureIntervalKey = "captureIntervalMinutes.v1"
    private static let selectedDisplaysKey = "selectedDisplayIDs.v1"
    private static let providerProfilesKey = "externalProviderProfiles.v1"
    private static let selectedProviderIDKey = "selectedProviderID.v1"
    private static let screenPermissionPromptShownKey = "screenPermissionPromptShown.v1"
    private static let ocrBackendKey = "ocrBackendPreference.v1"

    init(
        store: SQLiteStore,
        consent: ConsentManager,
        stateMachine: CaptureStateMachine,
        firewall: PrivacyFirewall,
        dedupEngine: DedupEngine,
        pipeline: CapturePipeline,
        scheduler: AdaptiveScheduler,
        enrichmentJobs: EnrichmentJobScheduler,
        activityMonitor: ActivityMonitoring,
        retentionEngine: RetentionEngine,
        keyStore: MasterKeyManaging,
        apiKeyStore: APIKeyStoring,
        captureService: DisplayImageCaptureService,
        providerConnector: ExternalProviderConnector,
        ocrWorker: OCRWorker,
        reportsBuilder: ReportsBuilder
    ) {
        self.store = store
        self.consent = consent
        self.stateMachine = stateMachine
        self.firewall = firewall
        self.dedupEngine = dedupEngine
        self.pipeline = pipeline
        self.scheduler = scheduler
        self.enrichmentJobs = enrichmentJobs
        self.activityMonitor = activityMonitor
        self.retentionEngine = retentionEngine
        self.keyStore = keyStore
        self.apiKeyStore = apiKeyStore
        self.captureService = captureService
        self.providerConnector = providerConnector
        self.ocrWorker = ocrWorker
        self.reportsBuilder = reportsBuilder
        chatOrchestrator = ChatOrchestrator(searcher: store)
    }

    static func makeDefault() -> RecallGuardViewModel {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let root = appSupport.appendingPathComponent("RecallGuard", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let dbPath = root.appendingPathComponent("recallguard.sqlite").path

        let store = try! SQLiteStore(databasePath: dbPath)
        let consent = ConsentManager()
        let stateMachine = CaptureStateMachine(initialState: .off)
        let firewall = PrivacyFirewall(preset: .strict)
        let captureService = DisplayImageCaptureService()
        let captureEngine = PluggableCaptureEngine(mode: .startStopPerCapture, captureService: captureService)
        let ocr = OCRWorker(maxConcurrent: 1)
        let dedup = DedupEngine()

        let pipeline = CapturePipeline(
            stateMachine: stateMachine,
            captureEngine: captureEngine,
            firewall: firewall,
            maskingEngine: MaskingEngine(),
            ocr: ocr,
            secureFieldMasker: AccessibilitySecureFieldMasker(),
            redactor: RedactionEngine(),
            keywordExtractor: KeywordExtractor(),
            dedup: dedup,
            store: store
        )

        return RecallGuardViewModel(
            store: store,
            consent: consent,
            stateMachine: stateMachine,
            firewall: firewall,
            dedupEngine: dedup,
            pipeline: pipeline,
            scheduler: AdaptiveScheduler(),
            enrichmentJobs: EnrichmentJobScheduler(),
            activityMonitor: ActivityMonitor(),
            retentionEngine: RetentionEngine(),
            keyStore: KeychainMasterKeyStore(),
            apiKeyStore: ExternalAPIKeyStore(),
            captureService: captureService,
            providerConnector: ExternalProviderConnector(),
            ocrWorker: ocr,
            reportsBuilder: ReportsBuilder()
        )
    }

    func bootstrap() async {
        hasAcceptedPolicy = await consent.hasAcceptedCapturePolicy()
        permissionState = await consent.screenRecordingPermissionState()
        externalSendAllowed = await consent.isExternalSendAllowed()

        installWakeCleanupObserver()
        loadCapturePreferences()
        await applyCapturePreferences()
        loadOCRPreferences()
        await applyOCRPreferences()
        loadProviderProfiles()
        await refreshDisplayTargets()

        if permissionState != .granted {
            captureState = await stateMachine.apply(.permissionMissing)
            if !defaults.bool(forKey: Self.screenPermissionPromptShownKey) {
                defaults.set(true, forKey: Self.screenPermissionPromptShownKey)
                presentScreenPermissionPrompt(reason: "first_launch")
            }
        } else {
            captureState = await stateMachine.state
        }

        await refreshSlices()
        ensureChatSeedMessage()
    }

    func acceptOnboarding() async {
        await consent.acceptCapturePolicy()
        hasAcceptedPolicy = true
    }

    @discardableResult
    func requestPermission() async -> Bool {
        _ = await consent.requestScreenRecordingPermission()
        permissionState = await consent.screenRecordingPermissionState()
        if permissionState == .granted {
            _ = await stateMachine.apply(.clearError)
            if await stateMachine.state == .needsPermission {
                _ = await stateMachine.apply(.disable)
            }
            captureState = await stateMachine.state
            showScreenPermissionPrompt = false
        } else {
            captureState = await stateMachine.apply(.permissionMissing)
        }
        return permissionState == .granted
    }

    func requestPermissionFromPrompt() async {
        let granted = await requestPermission()
        guard !granted else {
            return
        }

        if isRunningFromAppBundle {
            openScreenRecordingSettings()
            presentScreenPermissionPrompt(reason: "capture_attempt")
        } else {
            presentScreenPermissionPrompt(reason: "not_app_bundle")
        }
    }

    func dismissScreenPermissionPrompt() {
        showScreenPermissionPrompt = false
    }

    func openScreenRecordingSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    func withdrawConsent(deleteAllData: Bool) async {
        await consent.withdrawConsent()
        hasAcceptedPolicy = false
        externalSendAllowed = false
        captureLoopTask?.cancel()
        Task { await enrichmentJobs.cancelAll() }
        captureLoopTask = nil
        isRunningCaptureLoop = false
        captureState = await stateMachine.apply(.disable)
        if deleteAllData {
            try? PanicWiper(store: store, keyStore: keyStore).wipeEverything()
        }
        await refreshSlices()
    }

    func setExternalSend(_ enabled: Bool) async {
        await consent.setExternalSendAllowed(enabled)
        externalSendAllowed = enabled
    }

    func setProvider(task: ProviderTaskCategory, provider: LLMProviderKind) {
        providerRouting[task] = provider
    }

    func setPreset(_ preset: PrivacyPreset) async {
        privacyPreset = preset
        await firewall.updatePreset(preset)
    }

    func setOCRBackend(_ backend: OCRBackendPreference) async {
        ocrBackend = backend
        defaults.set(backend.rawValue, forKey: Self.ocrBackendKey)
        await ocrWorker.updatePreferredBackend(backend)
        ocrBackendStatus = await ocrWorker.backendStatusSummary()
        lastPipelineMessage = "OCR backend set to \(backend.rawValue)"
    }

    func applyDedupThresholds() async {
        let thresholds = DedupThresholds(
            stageAMaxDistance: Int(stageAMaxDistance.rounded()),
            stageBMinSimilarity: stageBMinSimilarity
        )
        await dedupEngine.updateThresholds(thresholds)
    }

    func setCaptureInterval(minutes: Double) async {
        let clamped = min(max(minutes, 0.5), 120)
        captureIntervalMinutes = clamped
        defaults.set(clamped, forKey: Self.captureIntervalKey)
        await scheduler.updateBaseInterval(seconds: clamped * 60)
    }

    func refreshDisplayTargets() async {
        let targets = await captureService.availableDisplayTargets()
        availableDisplays = targets

        let activeIDs = Set(targets.map(\.displayID))
        if !selectedDisplayIDs.isEmpty {
            selectedDisplayIDs = selectedDisplayIDs.intersection(activeIDs)
            if selectedDisplayIDs.isEmpty {
                selectedDisplayIDs = []
            }
        }
    }

    func setAllScreensEnabled(_ enabled: Bool) async {
        if enabled {
            selectedDisplayIDs = []
            await persistDisplaySelection()
        } else {
            let activeIDs = Set(availableDisplays.map(\.displayID))
            guard !activeIDs.isEmpty else { return }

            let suggested = await captureService.suggestedDisplayIDForFrontmostWindow()
            if let suggested, activeIDs.contains(suggested) {
                selectedDisplayIDs = [suggested]
            } else if let external = availableDisplays.first(where: { $0.displayID != CGMainDisplayID() })?.displayID {
                selectedDisplayIDs = [external]
            } else if let first = availableDisplays.first?.displayID {
                selectedDisplayIDs = [first]
            }

            await persistDisplaySelection()
        }
    }

    func isDisplayEnabled(_ id: UInt32) -> Bool {
        selectedDisplayIDs.isEmpty || selectedDisplayIDs.contains(id)
    }

    func setDisplay(id: UInt32, enabled: Bool) async {
        let allIDs = Set(availableDisplays.map(\.displayID))
        var working = selectedDisplayIDs.isEmpty ? allIDs : selectedDisplayIDs

        if enabled {
            working.insert(id)
        } else {
            working.remove(id)
        }

        if working.isEmpty {
            // Keep at least one display selected.
            working.insert(id)
        }

        if working == allIDs {
            selectedDisplayIDs = [] // Represent all screens as empty set.
        } else {
            selectedDisplayIDs = working
        }

        await persistDisplaySelection()
    }

    func runManualCaptureNow() async {
        guard developerDebugModeEnabled else {
            lastPipelineMessage = "Enable developer debug mode first"
            manualCaptureStatus = "Debug mode is disabled"
            manualCaptureProgress = 0
            return
        }

        guard permissionState == .granted else {
            lastPipelineMessage = "Screen Recording permission is required"
            manualCaptureStatus = "Missing Screen Recording permission"
            manualCaptureProgress = 0
            presentScreenPermissionPrompt(reason: "manual_capture")
            return
        }

        isManualCaptureRunning = true
        manualCaptureProgress = 0.04
        manualCaptureStatus = "Capturing screen..."

        let progressTicker = Task { [weak self] in
            var value = 0.04
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 140_000_000)
                value = min(value + 0.03, 0.92)
                await MainActor.run {
                    guard let self, self.isManualCaptureRunning else { return }
                    self.manualCaptureProgress = value
                    if value > 0.25 {
                        self.manualCaptureStatus = "Processing OCR and privacy rules..."
                    }
                }
            }
        }
        defer {
            progressTicker.cancel()
            isManualCaptureRunning = false
        }

        let result = await pipeline.runOnce(
            interval: captureIntervalMinutes * 60,
            neverStorePhrases: neverStorePhrases,
            ignoreState: true
        )
        handlePipelineResult(result, reasons: ["manual_debug_capture"])
        await refreshSlices()
        manualCaptureProgress = 1
        manualCaptureStatus = manualCaptureResultMessage(result)
        lastManualCaptureAt = Date()
    }

    func toggleCaptureEnabled() async {
        guard hasAcceptedPolicy else {
            lastPipelineMessage = "Accept policy first"
            return
        }

        if permissionState != .granted {
            captureState = await stateMachine.apply(.permissionMissing)
            presentScreenPermissionPrompt(reason: "capture_attempt")
            return
        }

        let current = await stateMachine.state
        if current == .on || current == .paused {
            captureLoopTask?.cancel()
            Task { await enrichmentJobs.cancelAll() }
            captureLoopTask = nil
            isRunningCaptureLoop = false
            captureState = await stateMachine.apply(.disable)
            lastPipelineMessage = "Capture OFF"
            return
        }

        if panicLockEnabled {
            lastPipelineMessage = "Locked. Use Unlock to resume capture"
            return
        }

        captureState = await stateMachine.apply(.enable)
        startLoopIfNeeded()
        lastPipelineMessage = "Capture ON"
    }

    func pauseResume() async {
        let current = await stateMachine.state
        if current == .on {
            captureState = await stateMachine.apply(.pause)
            captureLoopTask?.cancel()
            Task { await enrichmentJobs.cancelAll() }
            captureLoopTask = nil
            isRunningCaptureLoop = false
            lastPipelineMessage = "Paused"
        } else if current == .paused {
            captureState = await stateMachine.apply(.resume)
            startLoopIfNeeded()
            lastPipelineMessage = "Resumed"
        }
    }

    func stopAndLock() async {
        panicLockEnabled = true
        captureLoopTask?.cancel()
        Task { await enrichmentJobs.cancelAll() }
        captureLoopTask = nil
        isRunningCaptureLoop = false
        captureState = await stateMachine.apply(.lock)
        lastPipelineMessage = "Stop & Lock enabled"
    }

    func unlock() async {
        panicLockEnabled = false
        captureState = await stateMachine.apply(.unlock)
        lastPipelineMessage = "Unlocked"
    }

    func runRedactionTest(sampleText: String) {
        let redacted = RedactionEngine().redact(text: sampleText, extraNeverStorePhrases: neverStorePhrases)
        lastPipelineMessage = "Preview: \(redacted.text.prefix(150))"
    }

    func panicWipe() async {
        captureLoopTask?.cancel()
        Task { await enrichmentJobs.cancelAll() }
        captureLoopTask = nil
        isRunningCaptureLoop = false
        captureState = await stateMachine.apply(.disable)

        do {
            try PanicWiper(store: store, keyStore: keyStore).wipeEverything()
            lastPipelineMessage = "Panic wipe complete"
        } catch {
            lastPipelineMessage = "Panic wipe failed: \(error)"
        }
        await refreshSlices()
    }

    func refreshSlices() async {
        do {
            if searchText.isEmpty && appFilter.isEmpty && privacyFilter.isEmpty {
                slices = try store.allSlices().sorted { $0.tsStart > $1.tsStart }
            } else {
                slices = try store.search(
                    filter: SliceSearchFilter(
                        query: searchText,
                        appBundleID: appFilter.isEmpty ? nil : appFilter,
                        privacyFlag: privacyFilter.isEmpty ? nil : privacyFilter
                    )
                )
            }
            await refreshReports()
        } catch {
            lastPipelineMessage = "Failed loading slices: \(error)"
        }
    }

    func sendChatMessage() async {
        let question = chatInput.normalizedWhitespace()
        guard !question.isEmpty, !isChatResponding else {
            return
        }

        chatInput = ""
        chatMessages.append(ChatMessage(role: .user, text: question))
        isChatResponding = true
        chatStatus = "Planning retrieval..."

        defer {
            isChatResponding = false
        }

        if let reportPeriod = requestedReportPeriod(from: question) {
            chatStatus = "Building \(reportPeriod.rawValue) report..."
            let reportReply = await buildReportChatReply(period: reportPeriod)
            chatMessages.append(
                ChatMessage(
                    role: .assistant,
                    text: reportReply.text,
                    citations: reportReply.citations,
                    transparencyLabel: reportReply.transparency
                )
            )
            chatStatus = "Ready"
            return
        }

        let fallbackParsed = await chatOrchestrator.parseQuery(question)
        let provider = await resolveChatProvider()
        let plan = await buildRAGPlan(question: question, fallback: fallbackParsed, provider: provider)

        chatStatus = "Searching evidence..."
        let evidence = retrieveRAGSlices(plan: plan)
        let citations = evidence.prefix(12).map {
            Citation(entityID: $0.id, tsStart: $0.tsStart, tsEnd: $0.tsEnd, app: $0.frontApp.name, sessionTitle: $0.window.title)
        }

        guard !evidence.isEmpty else {
            let empty = "I couldn't find enough stored text for that range. Try broadening the date window or asking by app name."
            chatMessages.append(
                ChatMessage(
                    role: .assistant,
                    text: empty,
                    citations: [],
                    transparencyLabel: "RAG range: \(ISO8601.string(from: plan.range.start)) to \(ISO8601.string(from: plan.range.end))"
                )
            )
            chatStatus = "No evidence found."
            return
        }

        chatStatus = "Generating answer..."
        let answer = await generateAssistantAnswer(
            question: question,
            plan: plan,
            evidence: evidence,
            citations: citations,
            provider: provider
        )

        chatMessages.append(
            ChatMessage(
                role: .assistant,
                text: answer,
                citations: citations,
                transparencyLabel: "RAG range: \(ISO8601.string(from: plan.range.start)) to \(ISO8601.string(from: plan.range.end)) • \(plan.explanation)"
            )
        )
        chatStatus = "Ready"
    }

    func clearChat() {
        chatMessages.removeAll()
        ensureChatSeedMessage()
        chatStatus = "Ready"
    }

    func openCitation(_ citation: Citation) {
        if let loaded = try? store.slices(for: [citation.entityID]).first {
            selectedSlice = loaded
            return
        }
        if let local = slices.first(where: { $0.id == citation.entityID }) {
            selectedSlice = local
        }
    }

    var currentReports: [ActivityReport] {
        reportsByPeriod[selectedReportPeriod] ?? []
    }

    var selectedReport: ActivityReport? {
        let reports = currentReports
        guard !reports.isEmpty else { return nil }

        if let id = selectedReportIDs[selectedReportPeriod],
           let selected = reports.first(where: { $0.id == id })
        {
            return selected
        }
        return reports.first
    }

    func selectReport(_ reportID: String) {
        selectedReportIDs[selectedReportPeriod] = reportID
    }

    func refreshReports() async {
        isRefreshingReports = true
        defer { isRefreshingReports = false }

        do {
            let sourceSlices = try store.allSlices().sorted { $0.tsStart < $1.tsStart }
            let built = await reportsBuilder.buildReportsByPeriod(slices: sourceSlices)
            reportsByPeriod = built

            var newSelection = selectedReportIDs
            for period in ReportPeriod.allCases {
                let reports = built[period] ?? []
                if reports.isEmpty {
                    newSelection.removeValue(forKey: period)
                    continue
                }

                if let existing = newSelection[period], reports.contains(where: { $0.id == existing }) {
                    continue
                }
                newSelection[period] = reports.first?.id
            }
            selectedReportIDs = newSelection

            do {
                try persistReportsToStore(built, sourceSlices: sourceSlices)
            } catch {
                lastPipelineMessage = "Reports refreshed but summary persistence failed: \(error)"
            }
            lastReportsRefreshAt = Date()
        } catch {
            lastPipelineMessage = "Failed loading reports: \(error)"
        }
    }

    func exportSelectedReport() async {
        guard let report = selectedReport else {
            lastPipelineMessage = "No report selected to export"
            return
        }

        do {
            let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
            let destination = documents.appendingPathComponent("RecallGuardReports", isDirectory: true)
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            let file = destination.appendingPathComponent("\(report.id).md")
            try report.narrativeMarkdown.data(using: .utf8)?.write(to: file, options: .atomic)
            lastPipelineMessage = "Exported report to \(file.path)"
        } catch {
            lastPipelineMessage = "Report export failed: \(error)"
        }
    }

    private func requestedReportPeriod(from question: String) -> ReportPeriod? {
        let normalized = question.lowercased()

        if normalized.contains("monthly report") || normalized.contains("month report") || normalized.contains("monthly summary") {
            return .monthly
        }
        if normalized.contains("weekly report") || normalized.contains("week report") || normalized.contains("weekly summary") {
            return .weekly
        }
        if normalized.contains("daily report") || normalized.contains("day report") || normalized.contains("daily summary") || normalized.contains("today report") {
            return .daily
        }
        return nil
    }

    private func persistReportsToStore(
        _ built: [ReportPeriod: [ActivityReport]],
        sourceSlices: [TimeSlice]
    ) throws {
        for report in built[.daily] ?? [] {
            try store.upsertDailySummary(
                DailySummary(
                    dateISO: reportBucketISO(for: .daily, reportStart: report.rangeStart),
                    narrativeMarkdown: report.narrativeMarkdown,
                    summaryJSON: try summaryJSON(from: report),
                    themeTags: report.topKeywords,
                    topSessions: topSliceIDs(for: report, sourceSlices: sourceSlices)
                )
            )
        }

        for report in built[.weekly] ?? [] {
            try store.upsertWeeklySummary(
                WeeklySummary(
                    weekStartISO: reportBucketISO(for: .weekly, reportStart: report.rangeStart),
                    narrativeMarkdown: report.narrativeMarkdown,
                    summaryJSON: try summaryJSON(from: report),
                    themeTags: report.topKeywords,
                    topSessions: topSliceIDs(for: report, sourceSlices: sourceSlices)
                )
            )
        }

        for report in built[.monthly] ?? [] {
            try store.upsertMonthlySummary(
                MonthlySummary(
                    monthISO: reportBucketISO(for: .monthly, reportStart: report.rangeStart),
                    narrativeMarkdown: report.narrativeMarkdown,
                    summaryJSON: try summaryJSON(from: report),
                    themeTags: report.topKeywords,
                    topSessions: topSliceIDs(for: report, sourceSlices: sourceSlices)
                )
            )
        }
    }

    private func topSliceIDs(for report: ActivityReport, sourceSlices: [TimeSlice]) -> [UUID] {
        let inRange = sourceSlices.filter { slice in
            slice.tsStart < report.rangeEnd && slice.tsEnd > report.rangeStart
        }
        let ranked = inRange.sorted { lhs, rhs in
            let lhsDuration = lhs.tsEnd.timeIntervalSince(lhs.tsStart)
            let rhsDuration = rhs.tsEnd.timeIntervalSince(rhs.tsStart)
            if lhsDuration == rhsDuration {
                return lhs.tsStart > rhs.tsStart
            }
            return lhsDuration > rhsDuration
        }
        return ranked.prefix(16).map(\.id)
    }

    private func summaryJSON(from report: ActivityReport) throws -> String {
        let payload = PersistedReportSummaryPayload(
            reportID: report.id,
            period: report.period.rawValue,
            title: report.title,
            subtitle: report.subtitle,
            rangeStartISO8601: ISO8601.string(from: report.rangeStart),
            rangeEndISO8601: ISO8601.string(from: report.rangeEnd),
            highlights: report.highlights,
            topApps: report.topApps,
            topKeywords: report.topKeywords,
            sliceCount: report.sliceCount,
            sessionCount: report.sessionCount,
            activeSeconds: report.activeSeconds
        )
        let encoded = try JSONEncoder().encode(payload)
        guard let json = String(data: encoded, encoding: .utf8) else {
            return "{}"
        }
        return json
    }

    private func reportBucketISO(for period: ReportPeriod, reportStart: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current

        switch period {
        case .daily:
            formatter.dateFormat = "yyyy-MM-dd"
        case .weekly:
            formatter.dateFormat = "yyyy-'W'ww"
        case .monthly:
            formatter.dateFormat = "yyyy-MM"
        }
        return formatter.string(from: reportStart)
    }

    private func buildReportChatReply(period: ReportPeriod) async -> (text: String, citations: [Citation], transparency: String) {
        if (reportsByPeriod[period] ?? []).isEmpty {
            await refreshReports()
        }

        guard let report = reportsByPeriod[period]?.first else {
            return (
                text: "No \(period.rawValue) report is available yet. Start capture or run manual capture to generate timeline data first.",
                citations: [],
                transparency: "Report mode: \(period.rawValue)"
            )
        }

        let citedSlices: [TimeSlice]
        do {
            citedSlices = try store.search(
                filter: SliceSearchFilter(
                    query: "",
                    appBundleID: nil,
                    startDate: report.rangeStart,
                    endDate: report.rangeEnd,
                    privacyFlag: nil
                )
            )
        } catch {
            citedSlices = []
        }

        let citations = citedSlices.prefix(12).map {
            Citation(entityID: $0.id, tsStart: $0.tsStart, tsEnd: $0.tsEnd, app: $0.frontApp.name, sessionTitle: $0.window.title)
        }

        return (
            text: report.narrativeMarkdown + "\n\nYou can ask for a narrower date range or app-specific breakdown next.",
            citations: citations,
            transparency: "Report mode: \(period.rawValue) • Range: \(ISO8601.string(from: report.rangeStart)) to \(ISO8601.string(from: report.rangeEnd))"
        )
    }

    func exportData(includeObsidian: Bool = true) async {
        do {
            let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
            let destination = documents.appendingPathComponent("RecallGuardExport-\(exportStamp(Date()))", isDirectory: true)
            let exporter = Exporter(store: store)
            let result = try await exporter.export(to: destination, includeObsidian: includeObsidian)
            lastPipelineMessage = "Exported \(result.markdownFiles.count) markdown files to \(destination.path)"
        } catch {
            lastPipelineMessage = "Export failed: \(error)"
        }
    }

    var isAllScreensSelected: Bool {
        selectedDisplayIDs.isEmpty
    }

    var privacyPresetDescriptors: [PrivacyPresetDescriptor] {
        [
            PrivacyPresetDescriptor(
                preset: .strict,
                title: "Strict",
                summary: "Maximum privacy, least risk",
                details: [
                    "Blocks sensitive apps and OTP/password-like titles before OCR",
                    "Fails closed when secure-field accessibility masking is unavailable",
                    "Best for finance, credentials, and security-heavy workflows",
                ]
            ),
            PrivacyPresetDescriptor(
                preset: .balanced,
                title: "Balanced",
                summary: "Strong privacy with fewer skips",
                details: [
                    "Blocks known sensitive apps and obvious OTP/password titles",
                    "Runs OCR and redaction for normal productivity apps",
                    "Recommended default for most users",
                ]
            ),
            PrivacyPresetDescriptor(
                preset: .open,
                title: "Open",
                summary: "Capture-first mode",
                details: [
                    "Allows most app/window contexts",
                    "Relies mainly on post-OCR redaction and never-store phrases",
                    "Use only if you understand privacy tradeoffs",
                ]
            ),
        ]
    }

    func selectProvider(_ id: String) {
        guard let profile = providerProfiles.first(where: { $0.id == id }) else {
            return
        }

        selectedProviderID = id
        defaults.set(id, forKey: Self.selectedProviderIDKey)

        providerNameDraft = profile.name
        providerBaseURLDraft = profile.baseURL
        providerModelDraft = profile.modelName
        providerStyleDraft = profile.apiStyle
        providerReasoningEffortDraft = (profile.reasoningEffort?.normalizedWhitespace().lowercased()).flatMap {
            Self.allowedReasoningEfforts.contains($0) ? $0 : nil
        } ?? "none"
        providerKeyInput = ""
        providerConnectionStatus = "Not tested"
        if profile.requiresAPIKey {
            providerHasStoredKey = ((try? apiKeyStore.loadAPIKey(provider: providerKeyAlias(profile.id))) ?? nil) != nil
        } else {
            providerHasStoredKey = false
        }
    }

    func saveSelectedProviderProfile() {
        guard let index = providerProfiles.firstIndex(where: { $0.id == selectedProviderID }) else {
            providerConnectionStatus = "Select a provider first"
            return
        }

        guard let validated = validatedProviderDraft(
            name: providerNameDraft,
            baseURL: providerBaseURLDraft,
            modelName: providerModelDraft,
            apiStyle: providerStyleDraft,
            reasoningEffortDraft: providerReasoningEffortDraft
        ) else {
            return
        }

        providerProfiles[index].name = validated.name
        providerProfiles[index].baseURL = validated.baseURL
        providerProfiles[index].modelName = validated.modelName
        providerProfiles[index].apiStyle = validated.apiStyle
        providerProfiles[index].reasoningEffort = validated.reasoningEffort
        saveProviderProfiles()
        selectProvider(providerProfiles[index].id)
        providerConnectionStatus = "Provider settings saved"
    }

    func addCustomProvider() {
        guard let validated = validatedProviderDraft(
            name: providerNameDraft,
            baseURL: providerBaseURLDraft,
            modelName: providerModelDraft,
            apiStyle: providerStyleDraft,
            reasoningEffortDraft: providerReasoningEffortDraft
        ) else {
            return
        }

        let config = ExternalProviderConfig(
            id: "custom-\(UUID().uuidString.lowercased())",
            name: validated.name,
            baseURL: validated.baseURL,
            modelName: validated.modelName,
            apiStyle: validated.apiStyle,
            reasoningEffort: validated.reasoningEffort,
            isBuiltIn: false
        )

        providerProfiles.append(config)
        saveProviderProfiles()
        selectProvider(config.id)
        providerConnectionStatus = "Custom provider added"
    }

    func removeSelectedProvider() {
        guard let index = providerProfiles.firstIndex(where: { $0.id == selectedProviderID }) else {
            providerConnectionStatus = "Select a provider first"
            return
        }

        if providerProfiles[index].isBuiltIn {
            providerConnectionStatus = "Built-in providers cannot be removed"
            return
        }

        let providerID = providerProfiles[index].id
        providerProfiles.remove(at: index)
        try? apiKeyStore.deleteAPIKey(provider: providerKeyAlias(providerID))
        saveProviderProfiles()

        if let first = providerProfiles.first {
            selectProvider(first.id)
        } else {
            selectedProviderID = ""
            providerNameDraft = ""
            providerBaseURLDraft = ""
            providerModelDraft = ""
            providerStyleDraft = .openAIResponses
            providerReasoningEffortDraft = "none"
            providerHasStoredKey = false
            providerConnectionStatus = "Provider removed"
        }
    }

    func resetSelectedProviderToBuiltInDefault() {
        guard let selectedIndex = providerProfiles.firstIndex(where: { $0.id == selectedProviderID }) else {
            providerConnectionStatus = "Select a provider first"
            return
        }
        guard providerProfiles[selectedIndex].isBuiltIn else {
            providerConnectionStatus = "Only built-in profiles can be reset"
            return
        }
        guard let builtIn = ExternalProviderConfig.builtInDefaults.first(where: { $0.id == providerProfiles[selectedIndex].id }) else {
            providerConnectionStatus = "Default profile not found"
            return
        }

        providerProfiles[selectedIndex] = builtIn
        saveProviderProfiles()
        selectProvider(builtIn.id)
        providerConnectionStatus = "\(builtIn.name) restored to defaults"
    }

    func saveSelectedProviderAPIKey() {
        guard !selectedProviderID.isEmpty else {
            providerConnectionStatus = "Select a provider first"
            return
        }
        guard let profile = providerProfiles.first(where: { $0.id == selectedProviderID }) else {
            providerConnectionStatus = "Select a provider first"
            return
        }
        if !profile.requiresAPIKey {
            providerConnectionStatus = "\(profile.name) does not require an API key"
            providerHasStoredKey = false
            providerKeyInput = ""
            return
        }
        guard !providerKeyInput.isEmpty else {
            providerConnectionStatus = "API key cannot be empty"
            return
        }

        do {
            try apiKeyStore.saveAPIKey(providerKeyInput, provider: providerKeyAlias(selectedProviderID))
            providerKeyInput = ""
            providerHasStoredKey = true
            providerConnectionStatus = "API key saved in Keychain"
        } catch {
            providerConnectionStatus = "Failed to save API key: \(error)"
        }
    }

    func deleteSelectedProviderAPIKey() {
        guard !selectedProviderID.isEmpty else { return }

        do {
            try apiKeyStore.deleteAPIKey(provider: providerKeyAlias(selectedProviderID))
            providerHasStoredKey = false
            providerConnectionStatus = "API key deleted"
        } catch {
            providerConnectionStatus = "Failed to delete API key: \(error)"
        }
    }

    func testSelectedProviderConnection() async {
        isTestingProviderConnection = true
        defer { isTestingProviderConnection = false }

        guard let profile = providerProfiles.first(where: { $0.id == selectedProviderID }) else {
            providerConnectionStatus = "Select a provider first"
            return
        }

        do {
            let alias = providerKeyAlias(profile.id)
            let key = try apiKeyStore.loadAPIKey(provider: alias)
            if profile.requiresAPIKey, (key?.isEmpty != false) {
                providerConnectionStatus = "No API key stored for \(profile.name)"
                return
            }

            providerConnectionStatus = "Testing \(profile.name)..."
            let output = try await providerConnector.ping(config: profile, apiKey: key ?? "")
            providerConnectionStatus = "Connected. Response preview: \(output.prefix(120))"
        } catch {
            providerConnectionStatus = "Connection failed: \(error)"
        }
    }

    private func startLoopIfNeeded() {
        guard !isRunningCaptureLoop else {
            return
        }
        isRunningCaptureLoop = true

        captureLoopTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                let idle = self.activityMonitor.isUserIdle(idleThresholdSeconds: 90)
                let locked = self.activityMonitor.isScreenLocked()
                let decision = await self.scheduler.nextDecision(idle: idle, locked: locked, thermal: ProcessInfo.processInfo.thermalState)

                switch decision {
                case let .skip(reasons):
                    await MainActor.run {
                        self.lastPipelineMessage = "Skipped: \(reasons.joined(separator: ","))"
                    }
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                case let .capture(interval, reasons):
                    let result = await self.pipeline.runOnce(interval: interval, neverStorePhrases: self.neverStorePhrases)
                    await MainActor.run {
                        self.handlePipelineResult(result, reasons: reasons)
                    }
                    try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                }
            }

            await MainActor.run {
                self.isRunningCaptureLoop = false
            }
        }
    }

    private func handlePipelineResult(_ result: PipelineResult, reasons: [String]) {
        switch result {
        case let .stored(slice):
            lastPipelineMessage = "Stored slice \(slice.id.uuidString.prefix(6))"
            slices.insert(slice, at: 0)
            Task {
                try? retentionEngine.runCleanupIfAllowed(store: store, userIdle: true, appJustWoke: false)
            }
            if reasons.contains(where: { $0.contains("no_change") }) {
                Task { await scheduler.registerNoChange() }
            } else {
                Task { await scheduler.resetNoChangeBackoff() }
            }
        case let .skipped(reason):
            lastPipelineMessage = "Skipped: \(reason)"
        case let .duplicateMerged(stageA, stageB):
            lastPipelineMessage = "Merged duplicate (A:\(stageA) B:\(stageB))"
            Task { await scheduler.registerNoChange() }
        }
    }

    private func ensureChatSeedMessage() {
        guard chatMessages.isEmpty else { return }
        chatMessages = [
            ChatMessage(
                role: .assistant,
                text: "Ask me about your recent work, timelines, or patterns. Example: \"What have I been doing in the past few days?\""
            ),
        ]
    }

    private func loadOCRPreferences() {
        if let raw = defaults.string(forKey: Self.ocrBackendKey),
           let backend = OCRBackendPreference(rawValue: raw)
        {
            ocrBackend = backend
        } else {
            ocrBackend = .auto
        }
    }

    private func applyOCRPreferences() async {
        await ocrWorker.updatePreferredBackend(ocrBackend)
        ocrBackendStatus = await ocrWorker.backendStatusSummary()
    }

    private func buildRAGPlan(
        question: String,
        fallback: ParsedQuery,
        provider: ResolvedChatProvider
    ) async -> ChatRAGPlan {
        var plan = ChatRAGPlan(
            intent: fallback.intent,
            retrievalQuery: fallback.normalizedQuery,
            range: fallback.range,
            explanation: "fallback parse"
        )

        if case .none = provider {
            return plan
        }

        let prompt = """
        You convert questions into retrieval plans for a personal timeline database.
        Return JSON only with keys:
        - intent: one of ["find","summarize","patterns"]
        - query: short retrieval query string
        - start_iso8601: absolute ISO8601 timestamp
        - end_iso8601: absolute ISO8601 timestamp
        - reason: short explanation

        Current local time: \(ISO8601.string(from: Date()))
        User question: \(question)
        Fallback range start: \(ISO8601.string(from: fallback.range.start))
        Fallback range end: \(ISO8601.string(from: fallback.range.end))
        """

        guard let output = try? await runChatProviderPrompt(prompt: prompt, provider: provider),
              let payload = decodeLLMPlan(from: output)
        else {
            return plan
        }

        let intentRaw = (payload.intent ?? "").lowercased()
        let mappedIntent: ChatIntent
        switch intentRaw {
        case "summarize":
            mappedIntent = .summarize
        case "patterns", "explainpatterns", "explain_patterns":
            mappedIntent = .explainPatterns
        default:
            mappedIntent = .find
        }

        let start = payload.startISO8601.flatMap(ISO8601.parse) ?? fallback.range.start
        let end = payload.endISO8601.flatMap(ISO8601.parse) ?? fallback.range.end
        let range: DateInterval
        if end > start {
            range = DateInterval(start: start, end: end)
        } else {
            range = fallback.range
        }

        plan = ChatRAGPlan(
            intent: mappedIntent,
            retrievalQuery: (payload.query ?? "").normalizedWhitespace().isEmpty ? fallback.normalizedQuery : (payload.query ?? "").normalizedWhitespace(),
            range: range,
            explanation: (payload.reason ?? "llm plan").normalizedWhitespace()
        )

        return plan
    }

    private func retrieveRAGSlices(plan: ChatRAGPlan) -> [TimeSlice] {
        do {
            let filter = SliceSearchFilter(
                query: plan.retrievalQuery,
                startDate: plan.range.start,
                endDate: plan.range.end
            )
            let results = try store.search(filter: filter)
            return Array(results.prefix(24))
        } catch {
            lastPipelineMessage = "Chat retrieval failed: \(error)"
            return []
        }
    }

    private func generateAssistantAnswer(
        question: String,
        plan: ChatRAGPlan,
        evidence: [TimeSlice],
        citations: [Citation],
        provider: ResolvedChatProvider
    ) async -> String {
        let contextLines = evidence.prefix(12).enumerated().map { index, slice in
            let label = "[\(index + 1)]"
            let snippet = slice.textRedacted.replacingOccurrences(of: "\n", with: " ").prefix(240)
            return "\(label) \(ISO8601.string(from: slice.tsStart)) | \(slice.frontApp.name) | \(slice.window.title) | \(snippet)"
        }.joined(separator: "\n")

        switch provider {
        case .none:
            return localAnswerFromSlices(question: question, plan: plan, slices: evidence, citations: citations)
        case .external:
            let prompt = """
            You are RecallGuard's local memory assistant.
            Answer only from the retrieved evidence.
            If evidence is insufficient, say that clearly.
            Keep the answer concise and concrete.

            User question:
            \(question)

            Retrieval intent:
            \(plan.intent.rawValue)

            Evidence items:
            \(contextLines)

            End your answer with a short line: "Sources: [1], [2], ..."
            """

            if let output = try? await runChatProviderPrompt(prompt: prompt, provider: provider),
               !output.normalizedWhitespace().isEmpty
            {
                return output.normalizedWhitespace()
            }
            return localAnswerFromSlices(question: question, plan: plan, slices: evidence, citations: citations)
        }
    }

    private func localAnswerFromSlices(
        question: String,
        plan: ChatRAGPlan,
        slices: [TimeSlice],
        citations: [Citation]
    ) -> String {
        let timeHeader = "From \(displayTime(plan.range.start)) to \(displayTime(plan.range.end))"

        switch plan.intent {
        case .find:
            let lines = slices.prefix(6).map { slice in
                "- \(displayTime(slice.tsStart)): \(slice.frontApp.name) • \(slice.window.title)"
            }
            return ([timeHeader, "You were mainly doing:", lines.joined(separator: "\n"), sourceLine(for: citations)].joined(separator: "\n")).normalizedWhitespace()
        case .summarize:
            let summary = slices.prefix(8).map { slice in
                "\(slice.frontApp.name): \(slice.textRedacted.prefix(120))"
            }.joined(separator: "\n")
            return ([timeHeader, "Summary:", summary, sourceLine(for: citations)].joined(separator: "\n")).normalizedWhitespace()
        case .explainPatterns:
            let counts = Dictionary(grouping: slices, by: { $0.frontApp.name }).mapValues(\.count)
            let lines = counts.sorted { $0.value > $1.value }.prefix(6).map { "\($0.key): \($0.value) slices" }
            return ([timeHeader, "Patterns detected:", lines.joined(separator: "\n"), sourceLine(for: citations)].joined(separator: "\n")).normalizedWhitespace()
        }
    }

    private func sourceLine(for citations: [Citation]) -> String {
        let ids = citations.prefix(6).enumerated().map { "[\($0.offset + 1)]" }.joined(separator: ", ")
        return ids.isEmpty ? "Sources: none" : "Sources: \(ids)"
    }

    private func displayTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    private func resolveChatProvider() async -> ResolvedChatProvider {
        let selected = providerRouting[.chatAnswering] ?? .none
        switch selected {
        case .none:
            return .none
        case .ollama:
            guard externalSendAllowed else {
                return .none
            }
            guard let profile = providerProfiles.first(where: { $0.id == "ollama-api" }) else {
                return .none
            }
            let key = (try? apiKeyStore.loadAPIKey(provider: providerKeyAlias(profile.id))) ?? nil
            return .external(config: profile, apiKey: key ?? "")
        case .external:
            guard externalSendAllowed else {
                return .none
            }
            guard let profile = providerProfiles.first(where: { $0.id == selectedProviderID }) else {
                return .none
            }
            let key = (try? apiKeyStore.loadAPIKey(provider: providerKeyAlias(profile.id))) ?? nil
            if profile.requiresAPIKey, (key?.isEmpty != false) {
                return .none
            }
            return .external(config: profile, apiKey: key ?? "")
        }
    }

    private func runChatProviderPrompt(prompt: String, provider: ResolvedChatProvider) async throws -> String {
        switch provider {
        case .none:
            return ""
        case let .external(config, apiKey):
            return try await providerConnector.complete(config: config, apiKey: apiKey, prompt: prompt)
        }
    }

    private func decodeLLMPlan(from raw: String) -> LLMChatPlanPayload? {
        if let direct = raw.data(using: .utf8),
           let parsed = try? JSONDecoder().decode(LLMChatPlanPayload.self, from: direct)
        {
            return parsed
        }

        guard let range = raw.range(of: "\\{[\\s\\S]*\\}", options: .regularExpression) else {
            return nil
        }
        let json = String(raw[range])
        guard let data = json.data(using: .utf8) else {
            return nil
        }
        return try? JSONDecoder().decode(LLMChatPlanPayload.self, from: data)
    }

    private var neverStorePhrases: [String] {
        neverStorePhrasesRaw
            .split(separator: "\n")
            .map { String($0).normalizedWhitespace() }
            .filter { !$0.isEmpty }
    }

    private func loadCapturePreferences() {
        let storedInterval = defaults.double(forKey: Self.captureIntervalKey)
        if storedInterval > 0 {
            captureIntervalMinutes = min(max(storedInterval, 0.5), 120)
        } else {
            captureIntervalMinutes = 5
        }

        if let data = defaults.data(forKey: Self.selectedDisplaysKey),
           let ids = try? JSONDecoder().decode([UInt32].self, from: data)
        {
            selectedDisplayIDs = Set(ids)
        } else {
            selectedDisplayIDs = []
        }
    }

    private func applyCapturePreferences() async {
        await scheduler.updateBaseInterval(seconds: captureIntervalMinutes * 60)
        await captureService.updateSelectedDisplayIDs(Array(selectedDisplayIDs))
    }

    private func persistDisplaySelection() async {
        await captureService.updateSelectedDisplayIDs(Array(selectedDisplayIDs))
        let ids = Array(selectedDisplayIDs).sorted()
        if let data = try? JSONEncoder().encode(ids) {
            defaults.set(data, forKey: Self.selectedDisplaysKey)
        }
    }

    private func loadProviderProfiles() {
        if let data = defaults.data(forKey: Self.providerProfilesKey),
           let saved = try? JSONDecoder().decode([ExternalProviderConfig].self, from: data),
           !saved.isEmpty
        {
            providerProfiles = mergeBuiltIns(with: saved)
        } else {
            providerProfiles = ExternalProviderConfig.builtInDefaults
        }

        let selected = defaults.string(forKey: Self.selectedProviderIDKey)
        let targetID = selected.flatMap { id in
            providerProfiles.contains(where: { $0.id == id }) ? id : nil
        } ?? providerProfiles.first?.id ?? ""

        if !targetID.isEmpty {
            selectProvider(targetID)
        }
    }

    private func saveProviderProfiles() {
        if let data = try? JSONEncoder().encode(providerProfiles) {
            defaults.set(data, forKey: Self.providerProfilesKey)
        }
    }

    private func mergeBuiltIns(with saved: [ExternalProviderConfig]) -> [ExternalProviderConfig] {
        let savedByID = Dictionary(uniqueKeysWithValues: saved.map { ($0.id, $0) })
        var merged: [ExternalProviderConfig] = []

        for builtIn in ExternalProviderConfig.builtInDefaults {
            if let existing = savedByID[builtIn.id] {
                var hydrated = existing
                if hydrated.reasoningEffort?.normalizedWhitespace().isEmpty != false {
                    hydrated.reasoningEffort = builtIn.reasoningEffort
                }
                merged.append(hydrated)
            } else {
                merged.append(builtIn)
            }
        }

        let builtInIDs = Set(ExternalProviderConfig.builtInDefaults.map(\.id))
        let custom = saved.filter { !$0.isBuiltIn && !builtInIDs.contains($0.id) }
        merged.append(contentsOf: custom)
        return merged
    }

    private func providerKeyAlias(_ providerID: String) -> String {
        "provider.\(providerID)"
    }

    private func validatedProviderDraft(
        name rawName: String,
        baseURL rawBaseURL: String,
        modelName rawModelName: String,
        apiStyle: ExternalProviderAPIStyle,
        reasoningEffortDraft: String
    ) -> (name: String, baseURL: String, modelName: String, apiStyle: ExternalProviderAPIStyle, reasoningEffort: String?)? {
        let name = rawName.normalizedWhitespace().isEmpty ? "Custom Provider" : rawName.normalizedWhitespace()
        let modelName = rawModelName.normalizedWhitespace()
        guard !modelName.isEmpty else {
            providerConnectionStatus = "Model name is required"
            return nil
        }

        guard let baseURL = normalizedBaseURL(rawBaseURL) else {
            providerConnectionStatus = "Base URL is invalid"
            return nil
        }

        let normalizedEffort = normalizedReasoningEffort(reasoningEffortDraft, apiStyle: apiStyle)

        return (name, baseURL, modelName, apiStyle, normalizedEffort)
    }

    private func normalizedBaseURL(_ raw: String) -> String? {
        let trimmed = raw.normalizedWhitespace().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmed.isEmpty else { return nil }

        let withScheme: String
        if trimmed.contains("://") {
            withScheme = trimmed
        } else {
            withScheme = "https://\(trimmed)"
        }

        guard var components = URLComponents(string: withScheme) else {
            return nil
        }
        guard let host = components.host, !host.isEmpty else {
            return nil
        }
        if components.scheme?.isEmpty != false {
            components.scheme = "https"
        }
        guard let normalized = components.url?.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")) else {
            return nil
        }
        return normalized
    }

    private func normalizedReasoningEffort(_ raw: String, apiStyle: ExternalProviderAPIStyle) -> String? {
        guard apiStyle == .openAIResponses else {
            return nil
        }

        let normalized = raw.normalizedWhitespace().lowercased()
        guard Self.allowedReasoningEfforts.contains(normalized) else {
            return nil
        }
        return normalized == "none" ? nil : normalized
    }

    private static let allowedReasoningEfforts: Set<String> = ["none", "low", "medium", "high", "xhigh"]

    private func presentScreenPermissionPrompt(reason: String) {
        switch reason {
        case "first_launch":
            screenPermissionPromptMessage = "To start RecallGuard, allow Screen Recording. We only process frames in memory and store redacted text."
        case "manual_capture":
            screenPermissionPromptMessage = "Manual capture cannot run yet. Grant Screen Recording permission, then try Capture Screen Now again."
        case "not_app_bundle":
            screenPermissionPromptMessage = "Screen Recording cannot be granted to this process because it is not an app bundle. Build and launch `RecallGuard.app`, then grant permission to that app in System Settings."
        default:
            screenPermissionPromptMessage = "Capture is blocked until Screen Recording permission is granted. You can allow now or open System Settings."
        }
        screenPermissionPromptMessage += " " + permissionGuidanceText
        showScreenPermissionPrompt = true
    }

    private var isRunningFromAppBundle: Bool {
        Bundle.main.bundlePath.hasSuffix(".app")
    }

    private var permissionDisplayName: String {
        if let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String, !name.isEmpty {
            return name
        }
        if let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String, !name.isEmpty {
            return name
        }
        return "RecallGuard"
    }

    private var permissionBundleIdentifier: String {
        Bundle.main.bundleIdentifier ?? "unknown.bundle.id"
    }

    private func manualCaptureResultMessage(_ result: PipelineResult) -> String {
        switch result {
        case let .stored(slice):
            return "Stored slice \(slice.id.uuidString.prefix(6))"
        case let .duplicateMerged(stageA, stageB):
            return "Merged with previous slice (stageA:\(stageA), stageB:\(stageB)); no new row created"
        case let .skipped(reason):
            return "Skipped: \(humanReadableSkipReason(reason))"
        }
    }

    private func humanReadableSkipReason(_ reason: String) -> String {
        if reason == "never_store_phrase" {
            return "matched your never-store phrase list"
        }
        if reason == "no_image" {
            return "no frame was returned from the frontmost app window"
        }
        if reason == "capture_not_on" {
            return "capture engine was not in ON state"
        }
        if reason == "secure_field_mask_unavailable" {
            return "secure field masking unavailable in Strict mode"
        }
        if reason.contains("CaptureServiceError.noActiveWindow") || reason.contains("noActiveWindow") {
            return "could not resolve a capturable frontmost app window"
        }
        if reason.contains("CaptureServiceError.noDisplay") || reason.contains("noDisplay") {
            return "frontmost app window is outside your selected screen range"
        }
        if reason.contains("CaptureServiceError.noFrame") || reason.contains("noFrame") {
            return "failed to capture pixels from the frontmost app window"
        }
        if reason.contains("blocked_app:") || reason.contains("blocked_title") {
            return "blocked by privacy preset rule (\(reason))"
        }
        if reason.contains("pipeline_error") {
            return "pipeline error (\(reason))"
        }
        return reason
    }

    private func installWakeCleanupObserver() {
        guard wakeObserver == nil else { return }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                try? self.retentionEngine.runCleanupIfAllowed(store: self.store, userIdle: true, appJustWoke: true)
                await self.refreshSlices()
            }
        }
    }
}

private func exportStamp(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = .current
    formatter.dateFormat = "yyyyMMdd-HHmmss"
    return formatter.string(from: date)
}
