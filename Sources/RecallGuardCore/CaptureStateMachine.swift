import Foundation

public enum CaptureControlAction: Sendable {
    case enable
    case disable
    case pause
    case resume
    case lock
    case unlock
    case permissionMissing
    case recoverableError
    case clearError
}

public actor CaptureStateMachine {
    private(set) public var state: CaptureState

    public init(initialState: CaptureState = .off) {
        state = initialState
    }

    @discardableResult
    public func apply(_ action: CaptureControlAction) -> CaptureState {
        switch action {
        case .enable:
            if state != .locked {
                state = .on
            }
        case .disable:
            state = .off
        case .pause:
            if state == .on {
                state = .paused
            }
        case .resume:
            if state == .paused {
                state = .on
            }
        case .lock:
            state = .locked
        case .unlock:
            if state == .locked {
                state = .off
            }
        case .permissionMissing:
            state = .needsPermission
        case .recoverableError:
            state = .error
        case .clearError:
            if state == .error {
                state = .off
            }
        }
        return state
    }

    public var isCaptureAllowed: Bool {
        state == .on
    }

    public var isEmergencyLocked: Bool {
        state == .locked
    }
}
