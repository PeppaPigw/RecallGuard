import Foundation

public actor EnrichmentJobScheduler {
    private var tasks: [UUID: Task<Void, Never>] = [:]

    public init() {}

    @discardableResult
    public func schedule(trigger: EnrichmentTrigger, action: @escaping @Sendable () async -> Void) -> UUID {
        let id = UUID()
        let task = Task {
            await action()
        }
        tasks[id] = task
        return id
    }

    public func cancelAll() {
        for task in tasks.values {
            task.cancel()
        }
        tasks.removeAll()
    }
}
