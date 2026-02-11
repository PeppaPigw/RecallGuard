import CoreGraphics
import Foundation

public protocol ActivityMonitoring: Sendable {
    func isUserIdle(idleThresholdSeconds: TimeInterval) -> Bool
    func isScreenLocked() -> Bool
}

public struct ActivityMonitor: ActivityMonitoring {
    public init() {}

    public func isUserIdle(idleThresholdSeconds: TimeInterval = 120) -> Bool {
        let seconds = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .null)
        return seconds >= idleThresholdSeconds
    }

    public func isScreenLocked() -> Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else {
            return false
        }
        return (session["CGSSessionScreenIsLocked"] as? Bool) ?? false
    }
}
