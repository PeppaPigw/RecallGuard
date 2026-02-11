import Foundation

public struct MaskZone: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var displayID: UInt32
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(
        id: UUID = UUID(),
        displayID: UInt32,
        x: Double,
        y: Double,
        width: Double,
        height: Double
    ) {
        self.id = id
        self.displayID = displayID
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public enum RuleAction: String, Codable, Sendable {
    case skip
    case maskZone
    case redactPattern
    case reduceDetail
    case allow
}

public struct RuleCondition: Codable, Sendable {
    public var appBundleContains: [String]
    public var windowTitleContains: [String]
    public var requiredPreset: PrivacyPreset?
    public var hourStart: Int?
    public var hourEnd: Int?
    public var requiresManualHotkey: Bool
    public var always: Bool

    public init(
        appBundleContains: [String] = [],
        windowTitleContains: [String] = [],
        requiredPreset: PrivacyPreset? = nil,
        hourStart: Int? = nil,
        hourEnd: Int? = nil,
        requiresManualHotkey: Bool = false,
        always: Bool = false
    ) {
        self.appBundleContains = appBundleContains
        self.windowTitleContains = windowTitleContains
        self.requiredPreset = requiredPreset
        self.hourStart = hourStart
        self.hourEnd = hourEnd
        self.requiresManualHotkey = requiresManualHotkey
        self.always = always
    }
}

public struct PrivacyRule: Codable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var condition: RuleCondition
    public var action: RuleAction
    public var payload: String?

    public init(id: String, name: String, condition: RuleCondition, action: RuleAction, payload: String? = nil) {
        self.id = id
        self.name = name
        self.condition = condition
        self.action = action
        self.payload = payload
    }
}

public struct PrivacyEvaluationInput: Sendable {
    public var context: CaptureContext
    public var preset: PrivacyPreset
    public var now: Date
    public var manualHotkeyActive: Bool
    public var neverStorePhrases: [String]

    public init(
        context: CaptureContext,
        preset: PrivacyPreset,
        now: Date = Date(),
        manualHotkeyActive: Bool = false,
        neverStorePhrases: [String] = []
    ) {
        self.context = context
        self.preset = preset
        self.now = now
        self.manualHotkeyActive = manualHotkeyActive
        self.neverStorePhrases = neverStorePhrases
    }
}

public struct PrivacyEvaluationResult: Sendable {
    public var shouldSkip: Bool
    public var maskZones: [MaskZone]
    public var additionalRedactionTokens: [String]
    public var privacyFlags: [String]
    public var trace: [RuleTraceEntry]

    public init(
        shouldSkip: Bool,
        maskZones: [MaskZone],
        additionalRedactionTokens: [String],
        privacyFlags: [String],
        trace: [RuleTraceEntry]
    ) {
        self.shouldSkip = shouldSkip
        self.maskZones = maskZones
        self.additionalRedactionTokens = additionalRedactionTokens
        self.privacyFlags = privacyFlags
        self.trace = trace
    }
}

public actor PrivacyFirewall {
    private var preset: PrivacyPreset
    private var userRules: [PrivacyRule]
    private var perAppOverrides: [String: Bool]
    private var maskZones: [MaskZone]

    public init(preset: PrivacyPreset = .strict) {
        self.preset = preset
        userRules = []
        perAppOverrides = [:]
        maskZones = []
    }

    public func updatePreset(_ preset: PrivacyPreset) {
        self.preset = preset
    }

    public func currentPreset() -> PrivacyPreset {
        preset
    }

    public func setUserRules(_ rules: [PrivacyRule]) {
        userRules = rules
    }

    public func upsertMaskZone(_ zone: MaskZone) {
        if let index = maskZones.firstIndex(where: { $0.id == zone.id }) {
            maskZones[index] = zone
        } else {
            maskZones.append(zone)
        }
    }

    public func removeMaskZone(id: UUID) {
        maskZones.removeAll { $0.id == id }
    }

    public func listMaskZones(for displayID: UInt32) -> [MaskZone] {
        maskZones.filter { $0.displayID == displayID }
    }

    public func setAppOverride(bundleID: String, allowed: Bool) {
        perAppOverrides[bundleID.lowercased()] = allowed
    }

    public func evaluate(_ input: PrivacyEvaluationInput) -> PrivacyEvaluationResult {
        let app = input.context.frontApp.bundleID.lowercased()
        let title = input.context.window.title.lowercased()
        var shouldSkip = false
        var privacyFlags: [String] = []
        var trace: [RuleTraceEntry] = []

        if let override = perAppOverrides[app] {
            if !override {
                shouldSkip = true
                privacyFlags.append("blocked_app_override:\(app)")
                trace.append(RuleTraceEntry(ruleID: "override", reason: "Per-app override blocked capture", action: RuleAction.skip.rawValue))
            }
        }

        let defaults = defaultRules(for: input.preset)
        for rule in defaults + userRules where matches(rule: rule, app: app, title: title, input: input) {
            trace.append(RuleTraceEntry(ruleID: rule.id, reason: rule.name, action: rule.action.rawValue))
            switch rule.action {
            case .skip:
                shouldSkip = true
                privacyFlags.append("rule_skip:\(rule.id)")
            case .maskZone:
                privacyFlags.append("mask_zone_applied")
            case .redactPattern:
                privacyFlags.append("redact_rule:\(rule.id)")
            case .reduceDetail:
                privacyFlags.append("detail_reduced")
            case .allow:
                break
            }
        }

        for phrase in input.neverStorePhrases where !phrase.isEmpty {
            if title.localizedCaseInsensitiveContains(phrase) {
                shouldSkip = true
                privacyFlags.append("never_store_phrase_title")
                trace.append(RuleTraceEntry(ruleID: "never_store_phrase", reason: "Window title includes user never-store phrase", action: RuleAction.skip.rawValue))
            }
        }

        let zones = maskZones.filter { $0.displayID == input.context.source.displayID }
        if !zones.isEmpty {
            privacyFlags.append("mask_zone_applied")
        }

        return PrivacyEvaluationResult(
            shouldSkip: shouldSkip,
            maskZones: zones,
            additionalRedactionTokens: input.neverStorePhrases,
            privacyFlags: privacyFlags.uniqueLowercased(),
            trace: trace
        )
    }

    private func matches(rule: PrivacyRule, app: String, title: String, input: PrivacyEvaluationInput) -> Bool {
        if rule.condition.always {
            return true
        }

        if let requiredPreset = rule.condition.requiredPreset, requiredPreset != input.preset {
            return false
        }

        if rule.condition.requiresManualHotkey, !input.manualHotkeyActive {
            return false
        }

        if let start = rule.condition.hourStart, let end = rule.condition.hourEnd {
            let hour = Calendar.current.component(.hour, from: input.now)
            if !(start ... end).contains(hour) {
                return false
            }
        }

        if !rule.condition.appBundleContains.isEmpty {
            let matched = rule.condition.appBundleContains.contains { app.contains($0.lowercased()) }
            if matched {
                return true
            }
        }

        if !rule.condition.windowTitleContains.isEmpty {
            let matched = rule.condition.windowTitleContains.contains { title.contains($0.lowercased()) }
            if matched {
                return true
            }
        }

        return false
    }

    private func defaultRules(for preset: PrivacyPreset) -> [PrivacyRule] {
        let sensitiveApps = [
            "1password",
            "lastpass",
            "bitwarden",
            "authy",
            "duo",
            "bank",
            "wallet",
        ]

        let titleSensitiveTokens = ["password", "one-time code", "otp", "2fa", "verification code"]

        let base = [
            PrivacyRule(
                id: "default_block_sensitive_apps",
                name: "Block known sensitive app categories",
                condition: RuleCondition(appBundleContains: sensitiveApps),
                action: .skip
            ),
            PrivacyRule(
                id: "default_block_sensitive_titles",
                name: "Block sensitive authentication window titles",
                condition: RuleCondition(windowTitleContains: titleSensitiveTokens),
                action: .skip
            ),
        ]

        switch preset {
        case .strict:
            return base + [
                PrivacyRule(
                    id: "strict_browser_private",
                    name: "Block browser private/incognito-like windows",
                    condition: RuleCondition(windowTitleContains: ["incognito", "private browsing", "private"]),
                    action: .skip
                ),
            ]
        case .balanced:
            return base
        case .open:
            return [
                PrivacyRule(
                    id: "open_allow",
                    name: "Open preset allows most captures",
                    condition: RuleCondition(always: true),
                    action: .allow
                ),
            ]
        }
    }
}
