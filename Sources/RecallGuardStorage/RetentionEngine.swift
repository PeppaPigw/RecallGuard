import Foundation
import RecallGuardCore

public struct RetentionPolicy: Sendable {
    public var normalDays: Int
    public var sensitiveShortDays: Int
    public var keepDailySummariesForever: Bool

    public init(normalDays: Int = 30, sensitiveShortDays: Int = 7, keepDailySummariesForever: Bool = true) {
        self.normalDays = normalDays
        self.sensitiveShortDays = sensitiveShortDays
        self.keepDailySummariesForever = keepDailySummariesForever
    }
}

public struct RetentionEngine {
    private let policy: RetentionPolicy

    public init(policy: RetentionPolicy = RetentionPolicy()) {
        self.policy = policy
    }

    public func deleteAfter(for slice: TimeSlice, now: Date = Date()) -> Date? {
        switch slice.retentionClass {
        case .keepForever:
            return nil
        case .normal:
            return Calendar.current.date(byAdding: .day, value: policy.normalDays, to: slice.tsEnd)
        case .sensitiveShort:
            return Calendar.current.date(byAdding: .day, value: policy.sensitiveShortDays, to: slice.tsEnd)
        }
    }

    public func runCleanupIfAllowed(store: SQLiteStore, now: Date = Date(), userIdle: Bool, appJustWoke: Bool) throws {
        guard userIdle || appJustWoke else {
            return
        }

        let all = try store.allSlices()
        for slice in all {
            guard let deleteAfter = deleteAfter(for: slice, now: now) else {
                continue
            }

            if deleteAfter <= now {
                try store.deleteSlices(olderThan: now)
                break
            }
        }
    }
}
