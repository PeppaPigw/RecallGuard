import CoreGraphics
import Foundation

public enum ScreenRecordingPermissionState: String, Codable, Sendable {
    case granted
    case denied
    case unknown
}

public protocol ConsentStore: Sendable {
    func bool(forKey key: String) -> Bool
    func set(_ value: Bool, forKey key: String)
}

public final class UserDefaultsConsentStore: ConsentStore, @unchecked Sendable {
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func bool(forKey key: String) -> Bool {
        defaults.bool(forKey: key)
    }

    public func set(_ value: Bool, forKey key: String) {
        defaults.set(value, forKey: key)
    }
}

public actor ConsentManager {
    public static let acceptedPolicyKey = "userAcceptedCapturePolicy"
    public static let externalSendAllowedKey = "allowExternalRedactedSend"

    private let store: ConsentStore

    public init(store: ConsentStore = UserDefaultsConsentStore()) {
        self.store = store
    }

    public func hasAcceptedCapturePolicy() -> Bool {
        store.bool(forKey: Self.acceptedPolicyKey)
    }

    public func acceptCapturePolicy() {
        store.set(true, forKey: Self.acceptedPolicyKey)
    }

    public func withdrawConsent() {
        store.set(false, forKey: Self.acceptedPolicyKey)
        store.set(false, forKey: Self.externalSendAllowedKey)
    }

    public func setExternalSendAllowed(_ allowed: Bool) {
        store.set(allowed, forKey: Self.externalSendAllowedKey)
    }

    public func isExternalSendAllowed() -> Bool {
        store.bool(forKey: Self.externalSendAllowedKey)
    }

    public func screenRecordingPermissionState() -> ScreenRecordingPermissionState {
        let granted: Bool
        if Thread.isMainThread {
            granted = CGPreflightScreenCaptureAccess()
        } else {
            granted = DispatchQueue.main.sync { CGPreflightScreenCaptureAccess() }
        }

        if granted {
            return .granted
        }
        return .denied
    }

    @discardableResult
    public func requestScreenRecordingPermission() -> Bool {
        if Thread.isMainThread {
            return CGRequestScreenCaptureAccess()
        }
        return DispatchQueue.main.sync { CGRequestScreenCaptureAccess() }
    }
}
