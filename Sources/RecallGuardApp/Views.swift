import AppKit
import RecallGuardCore
import SwiftUI

enum WorkbenchTab: String, CaseIterable, Identifiable {
    case timeline
    case reports
    case search
    case captureStudio
    case privacy
    case providers

    var id: String { rawValue }

    var title: String {
        switch self {
        case .timeline: return "Timeline"
        case .reports: return "Reports"
        case .search: return "Chat"
        case .captureStudio: return "Capture Studio"
        case .privacy: return "Privacy Center"
        case .providers: return "Model Providers"
        }
    }

    var icon: String {
        switch self {
        case .timeline: return "clock.arrow.circlepath"
        case .reports: return "chart.bar.doc.horizontal"
        case .search: return "message"
        case .captureStudio: return "camera.aperture"
        case .privacy: return "shield.lefthalf.filled"
        case .providers: return "cpu"
        }
    }
}

struct MenuBarPanel: View {
    @EnvironmentObject private var model: RecallGuardViewModel
    @Binding var showMainWindow: Bool
    @Binding var showSearchOverlay: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Circle()
                    .fill(statusColor)
                    .frame(width: 9, height: 9)
                Text(menuHeadline)
                    .font(.headline)
            }

            Button(model.captureState == .on || model.captureState == .paused ? "Capture Off" : "Capture On") {
                Task { await model.toggleCaptureEnabled() }
            }
            .keyboardShortcut("o", modifiers: [.command, .shift])

            Button(model.captureState == .paused ? "Resume" : "Pause") {
                Task { await model.pauseResume() }
            }
            .keyboardShortcut("p", modifiers: [.command, .shift])

            if model.permissionState != .granted {
                Button("Grant Screen Permission") {
                    Task { await model.requestPermissionFromPrompt() }
                }
            }

            Button("Open App") {
                showMainWindow = true
                NSApp.activate(ignoringOtherApps: true)
            }

            Button("Search") {
                showSearchOverlay = true
                showMainWindow = true
                NSApp.activate(ignoringOtherApps: true)
            }
            .keyboardShortcut("f", modifiers: [.command, .shift])

            Button("Export") {
                Task { await model.exportData() }
            }

            Divider()

            Button("Manual Capture (Debug)") {
                Task { await model.runManualCaptureNow() }
            }

            Button("Stop & Lock") {
                Task { await model.stopAndLock() }
            }

            Button("Unlock") {
                Task { await model.unlock() }
            }
            .disabled(!model.panicLockEnabled)

            Button("Panic Wipe", role: .destructive) {
                Task { await model.panicWipe() }
            }

            Divider()
            Text(model.lastPipelineMessage)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(3)
        }
        .padding(12)
        .frame(width: 300)
    }

    private var menuHeadline: String {
        switch model.captureState {
        case .on:
            return "Logging ON"
        case .paused:
            return "Logging Paused"
        case .needsPermission:
            return "Needs Permission"
        case .error:
            return "Error"
        case .locked:
            return "Locked"
        case .off:
            return "Capture Off"
        }
    }

    private var statusColor: Color {
        switch model.captureState {
        case .on:
            return .green
        case .paused:
            return .yellow
        case .needsPermission, .error:
            return .orange
        case .locked:
            return .red
        case .off:
            return .gray
        }
    }
}

struct MainContentView: View {
    @EnvironmentObject private var model: RecallGuardViewModel
    @Binding var showSearchOverlay: Bool

    @State private var tab: WorkbenchTab = .timeline
    @Namespace private var tabIndicatorNamespace

    var body: some View {
        ZStack {
            LiquidBackdropView()

            if !model.hasAcceptedPolicy {
                OnboardingView()
            } else {
                NavigationSplitView {
                    sidebar
                } detail: {
                    detailView
                }
                .navigationSplitViewStyle(.balanced)
            }
        }
        .sheet(isPresented: $showSearchOverlay) {
            SearchOverlayView(showSearchOverlay: $showSearchOverlay)
                .environmentObject(model)
        }
        .alert("Screen Recording Permission Needed", isPresented: $model.showScreenPermissionPrompt) {
            Button("Allow Now") {
                Task { await model.requestPermissionFromPrompt() }
            }
            Button("Open Settings") {
                model.openScreenRecordingSettings()
            }
            Button("Later", role: .cancel) {
                model.dismissScreenPermissionPrompt()
            }
        } message: {
            Text(model.screenPermissionPromptMessage)
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 14) {
            LiquidCard {
                VStack(alignment: .leading, spacing: 8) {
                    Text("RecallGuard")
                        .font(LiquidTypography.display(30))
                    Text("Local-first memory with privacy firewall")
                        .font(LiquidTypography.caption)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 8) {
                        StatusBadge(title: statusTitle, color: statusColor)
                        StatusBadge(title: String(format: "%.1f min", model.captureIntervalMinutes), color: .blue)
                    }
                }
            }

            LiquidCard {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(WorkbenchTab.allCases) { item in
                        Button {
                            withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
                                tab = item
                            }
                        } label: {
                            HStack {
                                Image(systemName: item.icon)
                                    .frame(width: 20)
                                Text(item.title)
                                    .font(LiquidTypography.navigation(tab == item))
                                Spacer()
                            }
                            .padding(.vertical, 8)
                            .padding(.horizontal, 10)
                            .background(
                                ZStack {
                                    if tab == item {
                                        RoundedRectangle(cornerRadius: 10)
                                            .fill(Color.white.opacity(0.26))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 10)
                                                    .stroke(Color.white.opacity(0.35), lineWidth: 1)
                                            )
                                            .matchedGeometryEffect(
                                                id: "workbench-tab-highlight",
                                                in: tabIndicatorNamespace
                                            )
                                    }
                                }
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Spacer()

            LiquidCard {
                VStack(alignment: .leading, spacing: 8) {
                    Button(model.captureState == .on || model.captureState == .paused ? "Capture Off" : "Capture On") {
                        Task { await model.toggleCaptureEnabled() }
                    }
                    .buttonStyle(.borderedProminent)

                    Button(model.captureState == .paused ? "Resume" : "Pause") {
                        Task { await model.pauseResume() }
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding(16)
        .frame(minWidth: 270)
    }

    @ViewBuilder
    private var detailView: some View {
        VStack(spacing: 0) {
            topBar

            Group {
                switch tab {
                case .timeline:
                    TimelineView()
                case .reports:
                    ReportsView()
                case .search:
                    SearchPanelView()
                case .captureStudio:
                    CaptureStudioView()
                case .privacy:
                    PrivacyCenterView()
                case .providers:
                    ProvidersView()
                }
            }
            .padding(20)
        }
        .sheet(item: $model.selectedSlice) { slice in
            SliceDetailView(slice: slice)
        }
    }

    private var topBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(tab.title)
                    .font(LiquidTypography.display(30))
                Text(tabSubtitle)
                    .font(LiquidTypography.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            HStack(spacing: 8) {
                StatusBadge(title: statusTitle, color: statusColor)
                if model.permissionState != .granted {
                    StatusBadge(title: "Permission Required", color: .orange)
                }
            }
            Button(model.captureState == .on || model.captureState == .paused ? "Capture Off" : "Capture On") {
                Task { await model.toggleCaptureEnabled() }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            Button(model.captureState == .paused ? "Resume" : "Pause") {
                Task { await model.pauseResume() }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            Text(model.lastPipelineMessage)
                .font(LiquidTypography.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(maxWidth: 280, alignment: .trailing)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(.ultraThinMaterial)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.white.opacity(0.25)).frame(height: 1)
        }
    }

    private var statusTitle: String {
        switch model.captureState {
        case .on: return "Logging ON"
        case .paused: return "Paused"
        case .needsPermission: return "Needs Permission"
        case .error: return "Error"
        case .locked: return "Locked"
        case .off: return "Off"
        }
    }

    private var tabSubtitle: String {
        switch tab {
        case .timeline:
            return "Session timeline with searchable OCR slices"
        case .reports:
            return "Daily, weekly, and monthly activity narratives"
        case .search:
            return "Conversational recall with RAG citations"
        case .captureStudio:
            return "Capture interval, display targets, and OCR controls"
        case .privacy:
            return "Privacy preset policy and redaction guardrails"
        case .providers:
            return "Model routing and external provider connectivity"
        }
    }

    private var statusColor: Color {
        switch model.captureState {
        case .on: return .green
        case .paused: return .yellow
        case .needsPermission, .error: return .orange
        case .locked: return .red
        case .off: return .gray
        }
    }
}

struct OnboardingView: View {
    @EnvironmentObject private var model: RecallGuardViewModel

    var body: some View {
        VStack(spacing: 24) {
            LiquidCard {
                VStack(alignment: .leading, spacing: 16) {
                    Text("RecallGuard")
                        .font(LiquidTypography.display(52))
                    Text("Privacy-first recall for macOS")
                        .font(LiquidTypography.title(22))
                        .foregroundStyle(.secondary)

                    VStack(alignment: .leading, spacing: 10) {
                        Label("Captures frames in RAM only", systemImage: "memorychip")
                        Label("Stores redacted text only", systemImage: "text.viewfinder")
                        Label("Always-visible logging indicator", systemImage: "record.circle")
                        Label("Pause/Stop controls always available", systemImage: "pause.circle")
                    }
                    .font(.headline)

                    HStack(spacing: 10) {
                        Button("I Agree") {
                            Task { await model.acceptOnboarding() }
                        }
                        .buttonStyle(.borderedProminent)

                        Button("Check Permission") {
                            Task { await model.requestPermission() }
                        }
                        .buttonStyle(.bordered)

                    Button("Open Settings") {
                        model.openScreenRecordingSettings()
                    }
                    .buttonStyle(.bordered)
                    }

                    Text("Screen recording permission: \(model.permissionState.rawValue)")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Text(model.permissionGuidanceText)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: 900)
        }
        .padding(30)
    }
}

struct TimelineView: View {
    @EnvironmentObject private var model: RecallGuardViewModel
    @State private var page = 1
    private let pageSize = 100

    var body: some View {
        VStack(spacing: 12) {
            LiquidCard {
                HStack(spacing: 10) {
                    TextField("Keyword", text: $model.searchText)
                        .textFieldStyle(.roundedBorder)
                    TextField("App Bundle ID", text: $model.appFilter)
                        .textFieldStyle(.roundedBorder)
                    TextField("Privacy Flag", text: $model.privacyFilter)
                        .textFieldStyle(.roundedBorder)

                    Button("Apply") {
                        Task { await model.refreshSlices() }
                    }
                    .buttonStyle(.borderedProminent)
                }
            }

            LiquidCard {
                HStack(spacing: 10) {
                    MetricChip(title: "Visible Slices", value: "\(visibleSlices.count)")
                    MetricChip(title: "Active Time", value: renderActiveDuration(activeSeconds))
                    MetricChip(title: "Apps", value: "\(uniqueAppsCount)")
                    MetricChip(title: "Range", value: timelineRangeLabel)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if visibleSlices.isEmpty {
                LiquidCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("No timeline records yet")
                            .font(LiquidTypography.sectionTitle)
                        Text("Enable capture or run manual capture, then apply filters again.")
                            .font(LiquidTypography.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(groupedDaySections, id: \.day) { section in
                            VStack(alignment: .leading, spacing: 8) {
                                Text(dayHeader(section.day))
                                    .font(LiquidTypography.sectionTitle)
                                    .frame(maxWidth: .infinity, alignment: .leading)

                                ForEach(section.slices) { slice in
                                    SliceCard(slice: slice)
                                        .onTapGesture {
                                            model.selectedSlice = slice
                                        }
                                }
                            }
                        }

                        if model.slices.count > visibleSlices.count {
                            Button("Load More") {
                                page += 1
                            }
                            .buttonStyle(.bordered)
                            .padding(.top, 8)
                        }
                    }
                }
            }
        }
        .task(id: model.searchText + model.appFilter + model.privacyFilter) {
            await model.refreshSlices()
        }
    }

    private var visibleSlices: [TimeSlice] {
        Array(model.slices.prefix(pageSize * page))
    }

    private var groupedDaySections: [(day: Date, slices: [TimeSlice])] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: visibleSlices) { calendar.startOfDay(for: $0.tsStart) }
        return grouped.keys.sorted(by: >).map { day in
            (day: day, slices: (grouped[day] ?? []).sorted { $0.tsStart > $1.tsStart })
        }
    }

    private var activeSeconds: TimeInterval {
        visibleSlices.reduce(0) { total, slice in
            total + max(0, slice.tsEnd.timeIntervalSince(slice.tsStart))
        }
    }

    private var uniqueAppsCount: Int {
        Set(visibleSlices.map(\.frontApp.bundleID)).count
    }

    private var timelineRangeLabel: String {
        guard
            let newest = visibleSlices.map(\.tsStart).max(),
            let oldest = visibleSlices.map(\.tsStart).min()
        else {
            return "No data"
        }
        return "\(compactDayLabel(oldest)) - \(compactDayLabel(newest))"
    }

    private func renderActiveDuration(_ seconds: TimeInterval) -> String {
        let totalMinutes = Int((seconds / 60).rounded())
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        if hours == 0 {
            return "\(minutes)m"
        }
        return "\(hours)h \(minutes)m"
    }
}

struct ReportsView: View {
    @EnvironmentObject private var model: RecallGuardViewModel

    var body: some View {
        VStack(spacing: 12) {
            LiquidCard {
                HStack(spacing: 12) {
                    Picker("Report Period", selection: $model.selectedReportPeriod) {
                        Text("Daily").tag(ReportPeriod.daily)
                        Text("Weekly").tag(ReportPeriod.weekly)
                        Text("Monthly").tag(ReportPeriod.monthly)
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 360)

                    Spacer()

                    if model.isRefreshingReports {
                        ProgressView()
                            .controlSize(.small)
                    }

                    Button(model.isRefreshingReports ? "Rebuilding..." : "Rebuild Reports") {
                        Task { await model.refreshReports() }
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.isRefreshingReports)

                    Button("Export Current") {
                        Task { await model.exportSelectedReport() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.selectedReport == nil || model.isRefreshingReports)
                }

                if let refreshedAt = model.lastReportsRefreshAt {
                    Text("Last refreshed: \(cardTimestamp(refreshedAt))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }

            if model.currentReports.isEmpty {
                LiquidCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("No \(model.selectedReportPeriod.rawValue.capitalized) reports yet")
                            .font(.headline)
                        Text("Start capture or run manual capture to generate timeline slices, then rebuild reports.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Button("Refresh") {
                            Task { await model.refreshReports() }
                        }
                        .buttonStyle(.bordered)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Spacer()
            } else {
                HStack(alignment: .top, spacing: 12) {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(model.currentReports) { report in
                                let isSelected = model.selectedReport?.id == report.id
                                Button {
                                    model.selectReport(report.id)
                                } label: {
                                    LiquidCard {
                                        VStack(alignment: .leading, spacing: 8) {
                                            HStack {
                                                Text(report.title)
                                                    .font(.headline)
                                                Spacer()
                                                Text(renderActiveDuration(report.activeSeconds))
                                                    .font(.caption)
                                                    .foregroundStyle(.secondary)
                                            }
                                            Text(report.subtitle)
                                                .font(.subheadline)
                                                .foregroundStyle(.secondary)
                                            Text("\(report.sliceCount) slices • \(report.sessionCount) sessions")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 16)
                                            .stroke(
                                                isSelected ? Color.blue.opacity(0.7) : Color.clear,
                                                lineWidth: 2
                                            )
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .frame(maxWidth: 340)

                    if let report = model.selectedReport {
                        LiquidCard {
                            ScrollView {
                                VStack(alignment: .leading, spacing: 10) {
                                    Text(report.title)
                                        .font(.title2.bold())
                                    Text(report.subtitle)
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)

                                    HStack(spacing: 16) {
                                        StatusBadge(title: "\(report.sliceCount) slices", color: .blue)
                                        StatusBadge(title: "\(report.sessionCount) sessions", color: .teal)
                                        StatusBadge(title: renderActiveDuration(report.activeSeconds), color: .green)
                                    }

                                    if !report.topApps.isEmpty {
                                        Text("Top Apps")
                                            .font(.headline)
                                        Text(report.topApps.joined(separator: " • "))
                                            .font(.subheadline)
                                            .foregroundStyle(.secondary)
                                    }

                                    if !report.topKeywords.isEmpty {
                                        Text("Top Themes")
                                            .font(.headline)
                                        Text(report.topKeywords.prefix(10).joined(separator: ", "))
                                            .font(.subheadline)
                                            .foregroundStyle(.secondary)
                                    }

                                    if !report.highlights.isEmpty {
                                        Text("Highlights")
                                            .font(.headline)
                                        ForEach(report.highlights, id: \.self) { highlight in
                                            Text("• \(highlight)")
                                                .font(.subheadline)
                                        }
                                    }

                                    Divider()
                                    Text("Narrative")
                                        .font(.headline)
                                    Text(report.narrativeMarkdown)
                                        .font(.system(.body, design: .monospaced))
                                        .textSelection(.enabled)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
        }
        .task {
            if model.currentReports.isEmpty {
                await model.refreshReports()
            }
        }
    }

    private func renderActiveDuration(_ seconds: TimeInterval) -> String {
        let totalMinutes = Int((seconds / 60).rounded())
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        if hours == 0 {
            return "\(minutes)m"
        }
        return "\(hours)h \(minutes)m"
    }
}

struct SliceCard: View {
    let slice: TimeSlice

    var body: some View {
        LiquidCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(slice.frontApp.name)
                        .font(.headline)
                    Spacer()
                    Text(cardTimestamp(slice.tsStart))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Text(slice.window.title)
                    .font(.subheadline)
                    .foregroundStyle(.primary)

                Text(slice.textRedacted)
                    .font(.body)
                    .lineLimit(3)
                    .foregroundStyle(.secondary)

                HStack {
                    Text(slice.privacyFlags.joined(separator: ", "))
                        .font(.caption2)
                        .foregroundStyle(.orange)
                    Spacer()
                    Text(slice.keywords.prefix(4).joined(separator: ", "))
                        .font(.caption2)
                        .foregroundStyle(.blue)
                }
            }
        }
    }
}

struct SliceDetailView: View {
    @Environment(\.dismiss) private var dismiss
    let slice: TimeSlice

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Slice Detail")
                        .font(.title.bold())
                    Spacer()
                    Button("Close") {
                        dismiss()
                    }
                    .buttonStyle(.bordered)
                    .keyboardShortcut(.cancelAction)
                }
                Text("App: \(slice.frontApp.name) (\(slice.frontApp.bundleID))")
                Text("Window: \(slice.window.title)")
                Text("Time: \(ISO8601.string(from: slice.tsStart))")
                Text("Privacy Flags: \(slice.privacyFlags.joined(separator: ", "))")

                Divider()
                Text("Stored Redacted Text")
                    .font(.headline)
                Text(slice.textRedacted)
                    .textSelection(.enabled)

                Divider()
                Text("Why redacted / rule trace")
                    .font(.headline)
                ForEach(Array(slice.ruleTrace.enumerated()), id: \.offset) { _, item in
                    Text("• [\(item.action)] \(item.reason)")
                }
            }
            .padding(20)
        }
        .frame(minWidth: 620, minHeight: 540)
    }
}

struct CaptureStudioView: View {
    @EnvironmentObject private var model: RecallGuardViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                LiquidCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("OCR Engine")
                            .font(.headline)
                        Picker("Backend", selection: $model.ocrBackend) {
                            Text("Auto").tag(OCRBackendPreference.auto)
                            Text("Apple Vision").tag(OCRBackendPreference.vision)
                            Text("PaddleOCR").tag(OCRBackendPreference.paddleOCR)
                        }
                        .pickerStyle(.segmented)
                        .onChange(of: model.ocrBackend) { _, value in
                            Task { await model.setOCRBackend(value) }
                        }

                        Text("Auto/Paddle uses the local bridge script and falls back to Apple Vision when unavailable.")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        Text(model.ocrBackendStatus)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                LiquidCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Capture Interval")
                            .font(.headline)
                        HStack {
                            Slider(
                                value: $model.captureIntervalMinutes,
                                in: 0.5 ... 120,
                                step: 0.5
                            )
                            Text(String(format: "%.1f min", model.captureIntervalMinutes))
                                .monospacedDigit()
                                .frame(width: 90, alignment: .trailing)
                        }
                        .onChange(of: model.captureIntervalMinutes) { _, value in
                            Task { await model.setCaptureInterval(minutes: value) }
                        }
                        Text("Default is 5 minutes. Scheduler still adapts for idle/thermal/power.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                LiquidCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Screen Selection")
                            .font(.headline)

                        Toggle(
                            "All Screens",
                            isOn: Binding(
                                get: { model.isAllScreensSelected },
                                set: { value in
                                    Task { await model.setAllScreensEnabled(value) }
                                }
                            )
                        )

                        ForEach(model.availableDisplays) { display in
                            Toggle(
                                "\(display.label) (\(display.width)×\(display.height))",
                                isOn: Binding(
                                    get: { model.isDisplayEnabled(display.displayID) },
                                    set: { enabled in
                                        Task { await model.setDisplay(id: display.displayID, enabled: enabled) }
                                    }
                                )
                            )
                        }

                        Text("Capture follows PixPin-style behavior: OCR only runs on the frontmost app window. Screen selection limits which displays that window may come from.")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        Button("Refresh Displays") {
                            Task { await model.refreshDisplayTargets() }
                        }
                        .buttonStyle(.bordered)
                    }
                }

                LiquidCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Developer Debug Mode")
                            .font(.headline)
                        Toggle("Enable manual capture controls", isOn: $model.developerDebugModeEnabled)
                        Button(model.isManualCaptureRunning ? "Capturing..." : "Capture Screen Now") {
                            Task { await model.runManualCaptureNow() }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!model.developerDebugModeEnabled || model.isManualCaptureRunning)

                        if model.isManualCaptureRunning || model.manualCaptureProgress > 0 {
                            VStack(alignment: .leading, spacing: 6) {
                                ProgressView(value: model.manualCaptureProgress, total: 1)
                                    .progressViewStyle(.linear)
                                HStack {
                                    Text(model.manualCaptureStatus)
                                    Spacer()
                                    Text("\(Int((model.manualCaptureProgress * 100).rounded()))%")
                                        .monospacedDigit()
                                }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }
                        }

                        if let ts = model.lastManualCaptureAt {
                            Text("Last manual capture: \(cardTimestamp(ts))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                LiquidCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Developer dedup tuning")
                            .font(.headline)
                        HStack {
                            Text("Stage A max distance: \(Int(model.stageAMaxDistance))")
                            Slider(value: $model.stageAMaxDistance, in: 1 ... 32, step: 1)
                        }
                        HStack {
                            Text(String(format: "Stage B min similarity: %.2f", model.stageBMinSimilarity))
                            Slider(value: $model.stageBMinSimilarity, in: 0.5 ... 0.99, step: 0.01)
                        }
                        Button("Apply Thresholds") {
                            Task { await model.applyDedupThresholds() }
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
        }
    }
}

struct PrivacyCenterView: View {
    @EnvironmentObject private var model: RecallGuardViewModel
    @State private var deleteOnWithdraw = false
    @State private var sampleText = "OTP: 123456 and card 4111 1111 1111 1111"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                LiquidCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Privacy Presets")
                            .font(.headline)

                        Picker("Preset", selection: $model.privacyPreset) {
                            Text("Strict").tag(PrivacyPreset.strict)
                            Text("Balanced").tag(PrivacyPreset.balanced)
                            Text("Open").tag(PrivacyPreset.open)
                        }
                        .pickerStyle(.segmented)
                        .onChange(of: model.privacyPreset) { _, value in
                            Task { await model.setPreset(value) }
                        }

                        ForEach(model.privacyPresetDescriptors) { descriptor in
                            PrivacyPresetCard(
                                descriptor: descriptor,
                                isSelected: model.privacyPreset == descriptor.preset
                            )
                            .onTapGesture {
                                Task { await model.setPreset(descriptor.preset) }
                            }
                        }
                    }
                }

                LiquidCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("Allow sending redacted text externally", isOn: $model.externalSendAllowed)
                            .onChange(of: model.externalSendAllowed) { _, value in
                                Task { await model.setExternalSend(value) }
                            }

                        Text("External send is OFF by default and should only include redacted text.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                LiquidCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Never store phrases (one per line)")
                            .font(.headline)
                        TextEditor(text: $model.neverStorePhrasesRaw)
                            .frame(height: 100)
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.4)))
                    }
                }

                LiquidCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Redaction test mode")
                            .font(.headline)
                        TextEditor(text: $sampleText)
                            .frame(height: 100)
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.4)))
                        Button("Run Test") {
                            model.runRedactionTest(sampleText: sampleText)
                        }
                        .buttonStyle(.borderedProminent)
                        Text(model.lastPipelineMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                LiquidCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("Delete all data when withdrawing consent", isOn: $deleteOnWithdraw)
                        Button("Withdraw Consent", role: .destructive) {
                            Task { await model.withdrawConsent(deleteAllData: deleteOnWithdraw) }
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
        }
    }
}

struct ProvidersView: View {
    @EnvironmentObject private var model: RecallGuardViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                LiquidCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Task Routing")
                            .font(.headline)
                        ProviderPickerRow(
                            title: "Summarization",
                            selected: Binding(
                                get: { model.providerRouting[.summarization] ?? .none },
                                set: { model.setProvider(task: .summarization, provider: $0) }
                            )
                        )
                        ProviderPickerRow(
                            title: "Embeddings",
                            selected: Binding(
                                get: { model.providerRouting[.embeddings] ?? .none },
                                set: { model.setProvider(task: .embeddings, provider: $0) }
                            )
                        )
                        ProviderPickerRow(
                            title: "Chat Answering",
                            selected: Binding(
                                get: { model.providerRouting[.chatAnswering] ?? .none },
                                set: { model.setProvider(task: .chatAnswering, provider: $0) }
                            )
                        )
                    }
                }

                LiquidCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("External Providers")
                            .font(.headline)

                        Picker(
                            "Provider",
                            selection: Binding(
                                get: { model.selectedProviderID },
                                set: { model.selectProvider($0) }
                            )
                        ) {
                            ForEach(model.providerProfiles) { provider in
                                Text(provider.name).tag(provider.id)
                            }
                        }

                        TextField("Display name", text: $model.providerNameDraft)
                            .textFieldStyle(.roundedBorder)
                        TextField("Base URL", text: $model.providerBaseURLDraft)
                            .textFieldStyle(.roundedBorder)
                        TextField("Model name", text: $model.providerModelDraft)
                            .textFieldStyle(.roundedBorder)

                        Picker("API style", selection: $model.providerStyleDraft) {
                            Text("OpenAI Responses").tag(ExternalProviderAPIStyle.openAIResponses)
                            Text("OpenAI Chat").tag(ExternalProviderAPIStyle.openAIChatCompletions)
                            Text("Anthropic Messages").tag(ExternalProviderAPIStyle.anthropicMessages)
                        }
                        .pickerStyle(.segmented)
                        .onChange(of: model.providerStyleDraft) { _, value in
                            if value != .openAIResponses {
                                model.providerReasoningEffortDraft = "none"
                            }
                        }

                        Picker("Reasoning effort", selection: $model.providerReasoningEffortDraft) {
                            Text("None").tag("none")
                            Text("Low").tag("low")
                            Text("Medium").tag("medium")
                            Text("High").tag("high")
                            Text("XHigh").tag("xhigh")
                        }
                        .pickerStyle(.segmented)
                        .disabled(model.providerStyleDraft != .openAIResponses)

                        if model.providerStyleDraft == .openAIResponses {
                            Text("Reasoning effort is applied to OpenAI Responses-compatible providers.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        HStack {
                            Button("Save Provider") {
                                model.saveSelectedProviderProfile()
                            }
                            .buttonStyle(.bordered)

                            Button("Add Custom") {
                                model.addCustomProvider()
                            }
                            .buttonStyle(.borderedProminent)

                            Button("Remove Selected", role: .destructive) {
                                model.removeSelectedProvider()
                            }
                            .buttonStyle(.bordered)

                            Button("Reset Built-in") {
                                model.resetSelectedProviderToBuiltInDefault()
                            }
                            .buttonStyle(.bordered)
                        }

                        HStack {
                            SecureField("API key", text: $model.providerKeyInput)
                                .textFieldStyle(.roundedBorder)
                                .disabled(!model.selectedProviderRequiresAPIKey)
                            Button("Save Key") {
                                model.saveSelectedProviderAPIKey()
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(!model.selectedProviderRequiresAPIKey)
                            Button("Delete Key", role: .destructive) {
                                model.deleteSelectedProviderAPIKey()
                            }
                            .buttonStyle(.bordered)
                            .disabled(!model.selectedProviderRequiresAPIKey)
                        }

                        if !model.selectedProviderRequiresAPIKey {
                            Text(model.selectedProviderIsOllamaAPI
                                ? "Ollama 在 RecallGuard 中仅按第三方 API 方式调用，不走本地 SDK 路径，也不要求 API Key。"
                                : "当前 provider 配置为不需要 API Key。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        HStack {
                            Text(model.providerHasStoredKey ? "Key stored in Keychain" : "No key stored")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            if model.isTestingProviderConnection {
                                ProgressView()
                                    .controlSize(.small)
                            }
                            Button(model.isTestingProviderConnection ? "Testing..." : "Test Connection") {
                                Task { await model.testSelectedProviderConnection() }
                            }
                            .buttonStyle(.bordered)
                            .disabled(model.isTestingProviderConnection)
                        }

                        Text(model.providerConnectionStatus)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                LiquidCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Built-in profiles include Claude, DeepSeek, Kimi, Qwen, Auere, OpenAI-compatible, OpenRouter, Together, Fireworks, Groq, Mistral, Zhipu, and Ollama API.")
                        Text("You can add custom providers with your own base URL, model name, API style, and API key.")
                            .foregroundStyle(.secondary)
                    }
                    .font(.footnote)
                }
            }
        }
    }
}

struct ProviderPickerRow: View {
    let title: String
    @Binding var selected: LLMProviderKind

    var body: some View {
        HStack {
            Text(title)
                .frame(width: 140, alignment: .leading)
            Picker(title, selection: $selected) {
                Text("None").tag(LLMProviderKind.none)
                Text("Ollama").tag(LLMProviderKind.ollama)
                Text("External").tag(LLMProviderKind.external)
            }
            .pickerStyle(.segmented)
        }
    }
}

struct SearchPanelView: View {
    @EnvironmentObject private var model: RecallGuardViewModel

    var body: some View {
        VStack(spacing: 14) {
            LiquidCard {
                HStack(spacing: 10) {
                    Text("Conversation Mode")
                        .font(.headline)
                    Spacer()
                    if model.isChatResponding {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(model.chatStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("Clear") {
                        model.clearChat()
                    }
                    .buttonStyle(.bordered)
                }
            }

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(model.chatMessages) { message in
                            ChatBubble(message: message) { citation in
                                model.openCitation(citation)
                            }
                            .id(message.id)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .background(.ultraThinMaterial)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .onChange(of: model.chatMessages.count) { _, _ in
                    if let last = model.chatMessages.last?.id {
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo(last, anchor: .bottom)
                        }
                    }
                }
            }

            LiquidCard {
                VStack(spacing: 8) {
                    TextField("Ask: What have I been doing in the past few days?", text: $model.chatInput, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(1 ... 4)
                        .onSubmit {
                            Task { await model.sendChatMessage() }
                        }

                    HStack {
                        Text("Workflow: LLM plan -> RAG retrieval -> LLM answer")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(model.isChatResponding ? "Thinking..." : "Send") {
                            Task { await model.sendChatMessage() }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.isChatResponding || model.chatInput.normalizedWhitespace().isEmpty)
                    }
                }
            }
        }
    }
}

struct ChatBubble: View {
    let message: ChatMessage
    var openCitation: (Citation) -> Void

    var body: some View {
        HStack {
            if message.role == .assistant {
                bubbleContent
                Spacer(minLength: 48)
            } else {
                Spacer(minLength: 48)
                bubbleContent
            }
        }
        .padding(.horizontal, 8)
    }

    private var bubbleContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(message.role == .assistant ? "Assistant" : "You")
                .font(.caption.bold())
                .foregroundStyle(.secondary)

            Text(message.text)
                .textSelection(.enabled)

            if let label = message.transparencyLabel, !label.isEmpty {
                Text(label)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if !message.citations.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(message.citations.enumerated()), id: \.offset) { index, citation in
                            Button {
                                openCitation(citation)
                            } label: {
                                Text("[\(index + 1)] \(citation.app)")
                                    .font(.caption2)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
            }
        }
        .padding(12)
        .background(message.role == .assistant ? Color.white.opacity(0.18) : Color.blue.opacity(0.18))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

struct SearchOverlayView: View {
    @EnvironmentObject private var model: RecallGuardViewModel
    @Binding var showSearchOverlay: Bool

    var body: some View {
        ZStack {
            LiquidBackdropView()
            VStack(spacing: 12) {
                LiquidCard {
                    HStack {
                        TextField("Search stored text", text: $model.searchText)
                            .textFieldStyle(.roundedBorder)
                        Button("Go") {
                            Task { await model.refreshSlices() }
                        }
                        .buttonStyle(.borderedProminent)
                        Button("Close") {
                            showSearchOverlay = false
                        }
                    }
                }

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(model.slices.prefix(20)) { slice in
                            LiquidCard {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("\(slice.frontApp.name) · \(slice.window.title)")
                                        .font(.subheadline.bold())
                                    Text(slice.textRedacted)
                                        .font(.caption)
                                        .lineLimit(3)
                                }
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
        .frame(width: 820, height: 560)
        .onAppear {
            Task { await model.refreshSlices() }
        }
    }
}

struct PrivacyPresetCard: View {
    let descriptor: PrivacyPresetDescriptor
    let isSelected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(descriptor.title)
                    .font(.headline)
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
            }
            Text(descriptor.summary)
                .font(.subheadline)
                .foregroundStyle(.secondary)

            ForEach(descriptor.details, id: \.self) { line in
                Text("• \(line)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(isSelected ? Color.white.opacity(0.22) : Color.white.opacity(0.1))
        )
    }
}

struct LiquidCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(14)
            .background(.ultraThinMaterial)
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .stroke(Color.white.opacity(0.25), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .shadow(color: Color.black.opacity(0.08), radius: 14, x: 0, y: 8)
    }
}

struct StatusBadge: View {
    let title: String
    let color: Color

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
            Text(title)
                .font(LiquidTypography.badge)
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Color.white.opacity(0.25))
        .clipShape(Capsule())
    }
}

struct MetricChip: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.uppercased())
                .font(LiquidTypography.microLabel)
                .foregroundStyle(.secondary)
            Text(value)
                .font(LiquidTypography.title(16))
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.18))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

struct LiquidBackdropView: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var move = false

    var body: some View {
        let palette = backdropPalette

        ZStack {
            LinearGradient(
                colors: palette.gradient,
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            Circle()
                .fill(palette.blobA)
                .frame(width: 520, height: 520)
                .blur(radius: 40)
                .offset(x: move ? -280 : 260, y: move ? -180 : 140)

            Circle()
                .fill(palette.blobB)
                .frame(width: 460, height: 460)
                .blur(radius: 40)
                .offset(x: move ? 240 : -220, y: move ? 190 : -150)

            RoundedRectangle(cornerRadius: 200, style: .continuous)
                .fill(palette.blobC)
                .frame(width: 680, height: 260)
                .blur(radius: 46)
                .rotationEffect(.degrees(move ? 12 : -8))
                .offset(x: move ? -100 : 120, y: move ? 190 : -210)
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 8).repeatForever(autoreverses: true)) {
                move.toggle()
            }
        }
    }

    private var backdropPalette: BackdropPalette {
        if colorScheme == .dark {
            return BackdropPalette(
                gradient: [
                    Color(red: 0.07, green: 0.11, blue: 0.21),
                    Color(red: 0.08, green: 0.20, blue: 0.19),
                    Color(red: 0.15, green: 0.10, blue: 0.25),
                ],
                blobA: Color.cyan.opacity(0.34),
                blobB: Color.mint.opacity(0.28),
                blobC: Color.indigo.opacity(0.22)
            )
        }

        return BackdropPalette(
            gradient: [
                Color(red: 0.86, green: 0.93, blue: 0.98),
                Color(red: 0.90, green: 0.97, blue: 0.93),
                Color(red: 0.95, green: 0.91, blue: 0.99),
            ],
            blobA: Color.blue.opacity(0.26),
            blobB: Color.teal.opacity(0.22),
            blobC: Color.pink.opacity(0.18)
        )
    }
}

private struct BackdropPalette {
    let gradient: [Color]
    let blobA: Color
    let blobB: Color
    let blobC: Color
}

private enum LiquidTypography {
    static func display(_ size: CGFloat) -> Font {
        .custom("Avenir Next Heavy", size: size)
    }

    static func title(_ size: CGFloat) -> Font {
        .custom("Avenir Next Demi Bold", size: size)
    }

    static func navigation(_ selected: Bool) -> Font {
        .custom(selected ? "Avenir Next Demi Bold" : "Avenir Next Medium", size: 14)
    }

    static var sectionTitle: Font {
        .custom("Avenir Next Demi Bold", size: 20)
    }

    static var caption: Font {
        .custom("Avenir Next Medium", size: 12)
    }

    static var microLabel: Font {
        .custom("Avenir Next Bold", size: 10)
    }

    static var badge: Font {
        .custom("Avenir Next Bold", size: 11)
    }
}

private func cardTimestamp(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = .current
    formatter.dateStyle = .medium
    formatter.timeStyle = .short
    return formatter.string(from: date)
}

private func dayHeader(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = .current
    formatter.dateStyle = .full
    formatter.timeStyle = .none
    return formatter.string(from: date)
}

private func compactDayLabel(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = .current
    formatter.dateFormat = "MMM d"
    return formatter.string(from: date)
}
