import AppKit
import CoreGraphics
import Foundation
import IOKit.ps

#if canImport(ScreenCaptureKit)
import ScreenCaptureKit
#endif

public struct CaptureContext: Codable, Hashable, Sendable {
    public var source: SliceSource
    public var frontApp: FrontAppMetadata
    public var window: WindowMetadata

    public init(source: SliceSource, frontApp: FrontAppMetadata, window: WindowMetadata) {
        self.source = source
        self.frontApp = frontApp
        self.window = window
    }
}

public final class CapturedFrame: @unchecked Sendable {
    public let cgImage: CGImage?
    public let timestamp: Date
    public let context: CaptureContext

    public init(cgImage: CGImage?, timestamp: Date, context: CaptureContext) {
        self.cgImage = cgImage
        self.timestamp = timestamp
        self.context = context
    }
}

public struct DisplayTarget: Codable, Hashable, Identifiable, Sendable {
    public var id: UInt32 { displayID }
    public var displayID: UInt32
    public var label: String
    public var width: Int
    public var height: Int

    public init(displayID: UInt32, label: String, width: Int, height: Int) {
        self.displayID = displayID
        self.label = label
        self.width = width
        self.height = height
    }
}

public enum CaptureServiceError: Error {
    case permissionDenied
    case noDisplay
    case noActiveWindow
    case noFrame
}

public protocol ShareableContentDiscovering: Sendable {
    func availableDisplayIDs() async throws -> [UInt32]
}

public protocol FrontmostContextCollecting: Sendable {
    func collect(displayID: UInt32?) -> CaptureContext
}

public protocol FrameCaptureService: Sendable {
    func captureOnce() async throws -> CapturedFrame
}

public protocol DisplayCaptureConfiguring: Sendable {
    func updateSelectedDisplayIDs(_ ids: [UInt32]) async
    func selectedDisplayIDs() async -> [UInt32]
    func availableDisplayTargets() async -> [DisplayTarget]
    func suggestedDisplayIDForFrontmostWindow() async -> UInt32?
}

public struct ScreenCaptureKitDiscoverer: ShareableContentDiscovering {
    public init() {}

    public func availableDisplayIDs() async throws -> [UInt32] {
        #if canImport(ScreenCaptureKit)
        let content = try await SCShareableContent.current
        return content.displays.map { UInt32($0.displayID) }
        #else
        return [CGMainDisplayID()]
        #endif
    }
}

public struct FrontmostContextCollector: FrontmostContextCollecting {
    public init() {}

    public func collect(displayID: UInt32?) -> CaptureContext {
        let workspaceFrontApp = NSWorkspace.shared.frontmostApplication
        var windowTitle: String = "Unknown"
        var windowID: UInt32?
        var inferredDisplay: UInt32?
        var inferredFrontApp = FrontAppMetadata(
            bundleID: workspaceFrontApp?.bundleIdentifier ?? "Unknown",
            name: workspaceFrontApp?.localizedName ?? "Unknown",
            pid: workspaceFrontApp?.processIdentifier ?? -1
        )

        if let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] {
            let displayBoundsByID = Self.activeDisplayBoundsByID()
            let preferredMatches = Self.selectTopWindowEntriesByDisplay(
                from: info,
                allowedDisplayIDs: displayID.map { [$0] },
                displayBoundsByID: displayBoundsByID
            )
            let preferred = preferredMatches.first?.entry

            if let preferred {
                if let raw = preferred[kCGWindowName as String] as? String {
                    let normalized = raw.normalizedWhitespace()
                    if !normalized.isEmpty {
                        windowTitle = normalized
                    }
                }

                if let rawWindowID = preferred[kCGWindowNumber as String] as? NSNumber {
                    windowID = rawWindowID.uint32Value
                } else if let rawWindowID = preferred[kCGWindowNumber as String] as? Int {
                    windowID = UInt32(rawWindowID)
                }

                if let boundsTopLeft = Self.windowBoundsTopLeft(preferred),
                   let bounds = Self.windowBoundsInDisplaySpace(
                       fromTopLeft: boundsTopLeft,
                       displayBoundsByID: displayBoundsByID
                   )
                {
                    inferredDisplay = WindowGeometry.bestDisplayID(
                        for: bounds,
                        displayBoundsByID: displayBoundsByID,
                        allowed: nil
                    )
                }

                if let resolvedApp = Self.frontAppMetadata(from: preferred) {
                    inferredFrontApp = resolvedApp
                }
            }
        }

        let source = SliceSource(displayID: displayID ?? inferredDisplay ?? CGMainDisplayID(), spaceID: nil)
        return CaptureContext(source: source, frontApp: inferredFrontApp, window: WindowMetadata(title: windowTitle, windowID: windowID))
    }

    static func selectTopWindowEntriesByDisplay(
        from info: [[String: Any]],
        allowedDisplayIDs: Set<UInt32>?,
        displayBoundsByID: [UInt32: CGRect]
    ) -> [DisplayWindowMatch] {
        var matchedDisplays: Set<UInt32> = []
        var matches: [DisplayWindowMatch] = []

        for entry in info where isPrimaryCandidate(entry) {
            guard
                let boundsTopLeft = windowBoundsTopLeft(entry),
                let bounds = windowBoundsInDisplaySpace(
                    fromTopLeft: boundsTopLeft,
                    displayBoundsByID: displayBoundsByID
                ),
                let resolvedDisplay = WindowGeometry.bestDisplayID(
                    for: bounds,
                    displayBoundsByID: displayBoundsByID,
                    allowed: allowedDisplayIDs
                )
            else {
                continue
            }
            guard !matchedDisplays.contains(resolvedDisplay) else {
                continue
            }

            matchedDisplays.insert(resolvedDisplay)
            matches.append(DisplayWindowMatch(displayID: resolvedDisplay, entry: entry))

            if let allowedDisplayIDs, matchedDisplays.count >= allowedDisplayIDs.count {
                break
            }
        }

        return matches
    }

    private static func isPrimaryCandidate(_ entry: [String: Any]) -> Bool {
        let layer = (entry[kCGWindowLayer as String] as? NSNumber)?.intValue
            ?? (entry[kCGWindowLayer as String] as? Int)
            ?? 0
        let alpha = (entry[kCGWindowAlpha as String] as? NSNumber)?.doubleValue
            ?? (entry[kCGWindowAlpha as String] as? Double)
            ?? 1
        let onScreen = (entry[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue
            ?? (entry[kCGWindowIsOnscreen as String] as? Bool)
            ?? true

        guard layer == 0, alpha > 0.01, onScreen else {
            return false
        }

        if let bounds = windowBoundsTopLeft(entry) {
            return bounds.width > 40 && bounds.height > 30
        }
        return true
    }

    private static func entryOwnerPID(_ entry: [String: Any]) -> Int32? {
        if let number = entry[kCGWindowOwnerPID as String] as? NSNumber {
            return number.int32Value
        }
        if let value = entry[kCGWindowOwnerPID as String] as? Int32 {
            return value
        }
        if let value = entry[kCGWindowOwnerPID as String] as? Int {
            return Int32(value)
        }
        return nil
    }

    private static func windowBoundsTopLeft(_ entry: [String: Any]) -> CGRect? {
        guard let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary else {
            return nil
        }
        return CGRect(dictionaryRepresentation: boundsDict)
    }

    private static func windowBoundsInDisplaySpace(
        fromTopLeft boundsTopLeft: CGRect,
        displayBoundsByID: [UInt32: CGRect]
    ) -> CGRect? {
        guard !displayBoundsByID.isEmpty else { return nil }
        let desktopTopY = WindowGeometry.desktopTopY(displayBoundsByID: displayBoundsByID)
        return WindowGeometry.convertTopLeftToDisplaySpace(boundsTopLeft, desktopTopY: desktopTopY)
    }

    private static func activeDisplayBoundsByID() -> [UInt32: CGRect] {
        let ids = activeDisplayIDs()
        var result: [UInt32: CGRect] = [:]
        for id in ids {
            result[id] = CGDisplayBounds(id)
        }
        return result
    }

    private static func activeDisplayIDs() -> [UInt32] {
        var count: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &count)
        guard count > 0 else {
            return [CGMainDisplayID()]
        }

        var displays = Array(repeating: CGDirectDisplayID(), count: Int(count))
        let result = CGGetActiveDisplayList(count, &displays, &count)
        guard result == .success else {
            return [CGMainDisplayID()]
        }
        return displays.map { UInt32($0) }
    }

    static func frontAppMetadata(from entry: [String: Any]) -> FrontAppMetadata? {
        guard let pid = entryOwnerPID(entry) else {
            return nil
        }
        let running = NSRunningApplication(processIdentifier: pid)
        return FrontAppMetadata(
            bundleID: running?.bundleIdentifier ?? "Unknown",
            name: running?.localizedName ?? ((entry[kCGWindowOwnerName as String] as? String) ?? "Unknown"),
            pid: pid
        )
    }
}

public actor DisplayImageCaptureService: FrameCaptureService, DisplayCaptureConfiguring {
    private let contextCollector: FrontmostContextCollecting
    private var selectedDisplaySet: Set<UInt32>

    public init(contextCollector: FrontmostContextCollecting = FrontmostContextCollector()) {
        self.contextCollector = contextCollector
        selectedDisplaySet = [] // Empty means all active displays.
    }

    public func updateSelectedDisplayIDs(_ ids: [UInt32]) async {
        selectedDisplaySet = Set(ids)
    }

    public func selectedDisplayIDs() async -> [UInt32] {
        Array(selectedDisplaySet).sorted()
    }

    public func suggestedDisplayIDForFrontmostWindow() async -> UInt32? {
        let context = contextCollector.collect(displayID: nil)
        guard context.window.windowID != nil else {
            return nil
        }
        return context.source.displayID
    }

    public func availableDisplayTargets() async -> [DisplayTarget] {
        let ids = Self.activeDisplayIDs()
        let mainDisplayID = CGMainDisplayID()
        return ids.enumerated().map { index, id in
            let prefix = id == mainDisplayID ? "Main Display" : "Display \(index + 1)"
            return DisplayTarget(
                displayID: id,
                label: "\(prefix) • #\(id)",
                width: Int(CGDisplayPixelsWide(id)),
                height: Int(CGDisplayPixelsHigh(id))
            )
        }
    }

    public func captureOnce() async throws -> CapturedFrame {
        guard CGPreflightScreenCaptureAccess() else {
            throw CaptureServiceError.permissionDenied
        }

        let activeSet = Set(Self.activeDisplayIDs())
        guard !activeSet.isEmpty else {
            throw CaptureServiceError.noDisplay
        }

        let allowedDisplayIDs: Set<UInt32>
        if selectedDisplaySet.isEmpty {
            allowedDisplayIDs = activeSet
        } else {
            allowedDisplayIDs = selectedDisplaySet.intersection(activeSet)
        }
        guard !allowedDisplayIDs.isEmpty else {
            throw CaptureServiceError.noDisplay
        }

        if let multiCaptured = try Self.captureFrontmostWindowsAcrossDisplays(
            allowedDisplayIDs: allowedDisplayIDs,
            collector: contextCollector
        ) {
            return multiCaptured
        }

        let preferredDisplay = allowedDisplayIDs.count == 1 ? allowedDisplayIDs.first : nil
        var context = contextCollector.collect(displayID: preferredDisplay)

        guard let windowID = context.window.windowID else {
            throw CaptureServiceError.noActiveWindow
        }

        let capturePlan = try Self.makeWindowCapturePlan(windowID: windowID, allowedDisplayIDs: allowedDisplayIDs)
        if let resolvedDisplayID = capturePlan.primaryDisplayID {
            context.source.displayID = resolvedDisplayID
        }

        guard let image = Self.captureWindow(windowID: windowID, bounds: capturePlan.captureBounds) else {
            throw CaptureServiceError.noFrame
        }

        return CapturedFrame(cgImage: image, timestamp: Date(), context: context)
    }

    private static func captureFrontmostWindowsAcrossDisplays(
        allowedDisplayIDs: Set<UInt32>,
        collector: FrontmostContextCollecting
    ) throws -> CapturedFrame? {
        guard allowedDisplayIDs.count > 1 else {
            return nil
        }

        let orderedDisplays = allowedDisplayIDs.sorted()
        var entries: [WindowCaptureEntry] = []
        entries.reserveCapacity(orderedDisplays.count)

        for displayID in orderedDisplays {
            let context = collector.collect(displayID: displayID)
            guard let windowID = context.window.windowID else {
                continue
            }
            let plan = try makeWindowCapturePlan(windowID: windowID, allowedDisplayIDs: [displayID])
            guard let image = captureWindow(windowID: windowID, bounds: plan.captureBounds) else {
                continue
            }

            entries.append(
                WindowCaptureEntry(
                    image: image,
                    captureBounds: plan.captureBounds,
                    context: context,
                    resolvedDisplayID: plan.primaryDisplayID ?? displayID
                )
            )
        }

        guard entries.count >= 2 else {
            return nil
        }

        guard let mergedImage = compose(entries: entries) else {
            throw CaptureServiceError.noFrame
        }

        let primaryDisplay = entries.first?.resolvedDisplayID ?? CGMainDisplayID()
        let appNames = Array(Set(entries.map { $0.context.frontApp.name })).sorted()
        let bundleIDs = Array(Set(entries.map { $0.context.frontApp.bundleID })).sorted()
        let frontApp = FrontAppMetadata(
            bundleID: bundleIDs.count == 1 ? (bundleIDs.first ?? "Unknown") : "multi.app",
            name: appNames.count == 1 ? (appNames.first ?? "Unknown") : "Multiple Apps",
            pid: appNames.count == 1 ? (entries.first?.context.frontApp.pid ?? -1) : -1
        )
        let combinedTitle = entries.map { "\($0.context.frontApp.name): \($0.context.window.title)" }
            .joined(separator: " | ")
            .prefix(280)
        let mergedContext = CaptureContext(
            source: SliceSource(displayID: primaryDisplay),
            frontApp: frontApp,
            window: WindowMetadata(title: combinedTitle.isEmpty ? "Multi-display front windows" : String(combinedTitle), windowID: nil)
        )

        return CapturedFrame(cgImage: mergedImage, timestamp: Date(), context: mergedContext)
    }

    private static func compose(entries: [WindowCaptureEntry]) -> CGImage? {
        guard !entries.isEmpty else {
            return nil
        }

        var unionRect = entries[0].captureBounds
        for entry in entries.dropFirst() {
            unionRect = unionRect.union(entry.captureBounds)
        }

        let width = max(Int(unionRect.width.rounded(.up)), 1)
        let height = max(Int(unionRect.height.rounded(.up)), 1)
        guard
            let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else {
            return nil
        }

        context.interpolationQuality = .high
        context.setFillColor(NSColor.clear.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))

        for entry in entries {
            let localRect = CGRect(
                x: entry.captureBounds.minX - unionRect.minX,
                y: entry.captureBounds.minY - unionRect.minY,
                width: entry.captureBounds.width,
                height: entry.captureBounds.height
            ).integral
            context.draw(entry.image, in: localRect)
        }

        return context.makeImage()
    }

    private static func makeWindowCapturePlan(
        windowID: UInt32,
        allowedDisplayIDs: Set<UInt32>
    ) throws -> WindowCapturePlan {
        let allDisplayBounds = activeDisplayBoundsByID()
        let allowedBounds = allDisplayBounds.filter { allowedDisplayIDs.contains($0.key) }
        guard !allowedBounds.isEmpty else {
            throw CaptureServiceError.noDisplay
        }

        guard
            let topLeftBounds = windowBoundsTopLeft(windowID: windowID),
            let displaySpaceBounds = windowBoundsInDisplaySpace(
                fromTopLeft: topLeftBounds,
                displayBoundsByID: allDisplayBounds
            )
        else {
            return WindowCapturePlan(captureBounds: .null, primaryDisplayID: nil)
        }

        guard let clippedBounds = WindowGeometry.clip(rect: displaySpaceBounds, to: allowedBounds) else {
            throw CaptureServiceError.noDisplay
        }

        let primaryDisplayID = WindowGeometry.bestDisplayID(
            for: displaySpaceBounds,
            displayBoundsByID: allowedBounds,
            allowed: allowedDisplayIDs
        )

        return WindowCapturePlan(captureBounds: clippedBounds, primaryDisplayID: primaryDisplayID)
    }

    private static func windowBoundsTopLeft(windowID: UInt32) -> CGRect? {
        guard
            let info = CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(windowID)) as? [[String: Any]],
            let entry = info.first,
            let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary
        else {
            return nil
        }
        return CGRect(dictionaryRepresentation: boundsDict)
    }

    private static func windowBoundsInDisplaySpace(
        fromTopLeft boundsTopLeft: CGRect,
        displayBoundsByID: [UInt32: CGRect]
    ) -> CGRect? {
        guard !displayBoundsByID.isEmpty else { return nil }
        let desktopTopY = WindowGeometry.desktopTopY(displayBoundsByID: displayBoundsByID)
        return WindowGeometry.convertTopLeftToDisplaySpace(boundsTopLeft, desktopTopY: desktopTopY)
    }

    private static func captureWindow(windowID: UInt32, bounds: CGRect) -> CGImage? {
        let cgWindowID = CGWindowID(windowID)
        let captureBounds = bounds.isNull ? .null : bounds.standardized.integral

        if let direct = CGWindowListCreateImage(
            captureBounds,
            .optionIncludingWindow,
            cgWindowID,
            [.bestResolution, .boundsIgnoreFraming]
        ) {
            return direct
        }

        if let fallback = CGWindowListCreateImage(
            captureBounds,
            .optionIncludingWindow,
            cgWindowID,
            .bestResolution
        ) {
            return fallback
        }

        return nil
    }

    private static func activeDisplayIDs() -> [UInt32] {
        var count: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &count)
        guard count > 0 else {
            return [CGMainDisplayID()]
        }

        var displays = Array(repeating: CGDirectDisplayID(), count: Int(count))
        let result = CGGetActiveDisplayList(count, &displays, &count)
        guard result == .success else {
            return [CGMainDisplayID()]
        }
        return displays.map { UInt32($0) }.sorted { lhs, rhs in
            let leftBounds = CGDisplayBounds(lhs)
            let rightBounds = CGDisplayBounds(rhs)

            if abs(leftBounds.origin.x - rightBounds.origin.x) > 0.5 {
                return leftBounds.origin.x < rightBounds.origin.x
            }
            if abs(leftBounds.origin.y - rightBounds.origin.y) > 0.5 {
                return leftBounds.origin.y > rightBounds.origin.y
            }
            return lhs < rhs
        }
    }

    private static func activeDisplayBoundsByID() -> [UInt32: CGRect] {
        var result: [UInt32: CGRect] = [:]
        for id in activeDisplayIDs() {
            result[id] = CGDisplayBounds(id)
        }
        return result
    }
}

private struct WindowCapturePlan {
    var captureBounds: CGRect
    var primaryDisplayID: UInt32?
}

struct DisplayWindowMatch {
    var displayID: UInt32
    var entry: [String: Any]
}

private struct WindowCaptureEntry {
    var image: CGImage
    var captureBounds: CGRect
    var context: CaptureContext
    var resolvedDisplayID: UInt32
}

enum WindowGeometry {
    static func desktopTopY(displayBoundsByID: [UInt32: CGRect]) -> CGFloat {
        let mainID = CGMainDisplayID()
        if let mainBounds = displayBoundsByID[mainID] {
            return mainBounds.maxY
        }
        return CGDisplayBounds(mainID).maxY
    }

    static func convertTopLeftToDisplaySpace(_ boundsTopLeft: CGRect, desktopTopY: CGFloat) -> CGRect {
        CGRect(
            x: boundsTopLeft.origin.x,
            y: desktopTopY - boundsTopLeft.origin.y - boundsTopLeft.height,
            width: boundsTopLeft.width,
            height: boundsTopLeft.height
        )
    }

    static func bestDisplayID(
        for rect: CGRect,
        displayBoundsByID: [UInt32: CGRect],
        allowed: Set<UInt32>?
    ) -> UInt32? {
        var bestID: UInt32?
        var bestArea: CGFloat = 0

        for (displayID, bounds) in displayBoundsByID {
            if let allowed, !allowed.contains(displayID) {
                continue
            }
            let area = rect.intersection(bounds).area
            if area > bestArea {
                bestArea = area
                bestID = displayID
            }
        }

        guard bestArea > 0 else {
            return nil
        }
        return bestID
    }

    static func clip(rect: CGRect, to displayBoundsByID: [UInt32: CGRect]) -> CGRect? {
        var clipped: CGRect?

        for bounds in displayBoundsByID.values {
            let intersection = rect.intersection(bounds)
            guard !intersection.isNull, intersection.width > 0, intersection.height > 0 else {
                continue
            }

            if let existing = clipped {
                clipped = existing.union(intersection)
            } else {
                clipped = intersection
            }
        }

        guard let clipped, clipped.width > 0, clipped.height > 0 else {
            return nil
        }
        return clipped
    }
}

private extension CGRect {
    var area: CGFloat {
        max(0, width) * max(0, height)
    }
}

public struct SyntheticFrameCaptureService: FrameCaptureService {
    private let text: String
    private let context: CaptureContext

    public init(text: String, context: CaptureContext) {
        self.text = text
        self.context = context
    }

    public func captureOnce() async throws -> CapturedFrame {
        let size = CGSize(width: 900, height: 220)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context2 = CGContext(
            data: nil,
            width: Int(size.width),
            height: Int(size.height),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw CaptureServiceError.noFrame
        }

        context2.setFillColor(NSColor.black.cgColor)
        context2.fill(CGRect(origin: .zero, size: size))

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 36, weight: .semibold),
            .foregroundColor: NSColor.white,
        ]
        let attributed = NSAttributedString(string: text, attributes: attrs)
        attributed.draw(at: CGPoint(x: 20, y: 90))

        guard let image = context2.makeImage() else {
            throw CaptureServiceError.noFrame
        }

        return CapturedFrame(cgImage: image, timestamp: Date(), context: context)
    }
}

public enum PowerState {
    case battery
    case charging
}

public struct PowerStateReader {
    public init() {}

    public func currentState() -> PowerState {
        guard
            let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
            let list = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef],
            let ps = list.first,
            let description = IOPSGetPowerSourceDescription(snapshot, ps)?.takeUnretainedValue() as? [String: Any],
            let state = description[kIOPSPowerSourceStateKey as String] as? String
        else {
            return .charging
        }
        return state == kIOPSBatteryPowerValue ? .battery : .charging
    }

    public func isLowPowerModeEnabled() -> Bool {
        ProcessInfo.processInfo.isLowPowerModeEnabled
    }
}

public enum CaptureDecision: Sendable {
    case capture(interval: TimeInterval, reasons: [String])
    case skip(reasons: [String])
}

public struct AdaptiveSchedulerConfig: Sendable {
    public var baseInterval: TimeInterval
    public var noChangeBackoff: [TimeInterval]

    public init(baseInterval: TimeInterval = 300, noChangeBackoff: [TimeInterval] = [300, 600, 1200]) {
        self.baseInterval = baseInterval
        self.noChangeBackoff = noChangeBackoff
    }
}

public actor AdaptiveScheduler {
    private var baseInterval: TimeInterval
    private let backoffMultipliers: [Double]
    private let powerStateReader: PowerStateReader
    private var noChangeStreak: Int

    public init(config: AdaptiveSchedulerConfig = AdaptiveSchedulerConfig(), powerStateReader: PowerStateReader = PowerStateReader()) {
        baseInterval = max(15, config.baseInterval)
        let baseline = max(config.baseInterval, 1)
        let inferred = config.noChangeBackoff.map { max(1.0, $0 / baseline) }
        backoffMultipliers = inferred.isEmpty ? [1.0, 2.0, 4.0] : inferred
        self.powerStateReader = powerStateReader
        noChangeStreak = 0
    }

    public func updateBaseInterval(seconds: TimeInterval) {
        baseInterval = max(15, seconds)
    }

    public func currentBaseInterval() -> TimeInterval {
        baseInterval
    }

    public func resetNoChangeBackoff() {
        noChangeStreak = 0
    }

    public func registerNoChange() {
        noChangeStreak = min(noChangeStreak + 1, backoffMultipliers.count - 1)
    }

    public func nextDecision(idle: Bool, locked: Bool, thermal: ProcessInfo.ThermalState) -> CaptureDecision {
        if idle || locked {
            return .skip(reasons: ["idle_or_locked"])
        }

        let multiplier = backoffMultipliers[max(0, min(noChangeStreak, backoffMultipliers.count - 1))]
        var interval = baseInterval * multiplier
        var reasons: [String] = []

        if thermal == .serious || thermal == .critical {
            interval = max(interval, baseInterval * 2)
            reasons.append("thermal_\(thermal.rawValue)")
        }

        if powerStateReader.isLowPowerModeEnabled() || powerStateReader.currentState() == .battery {
            interval = max(interval, baseInterval * 2)
            reasons.append("low_power")
        }

        if noChangeStreak > 0 {
            reasons.append("no_change_backoff_\(noChangeStreak)")
        }

        return .capture(interval: interval, reasons: reasons)
    }
}

public actor PluggableCaptureEngine {
    private let mode: CaptureMode
    private let captureService: FrameCaptureService

    public init(mode: CaptureMode = .startStopPerCapture, captureService: FrameCaptureService = DisplayImageCaptureService()) {
        self.mode = mode
        self.captureService = captureService
    }

    public func captureOnce() async throws -> CapturedFrame {
        switch mode {
        case .startStopPerCapture:
            return try await captureService.captureOnce()
        case .streamThenSample:
            return try await captureService.captureOnce()
        }
    }
}
