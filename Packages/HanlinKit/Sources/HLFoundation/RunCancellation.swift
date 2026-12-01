import Foundation

/// A stopped run stays stopped, including model rounds registered during cancellation.
public final class RunCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false
    private var producers: [UUID: Task<Void, Never>] = [:]

    public init() {}

    public var isCancelled: Bool { lock.withLock { stopped } }

    public func checkCancellation() throws {
        try Task.checkCancellation()
        if isCancelled { throw CancellationError() }
    }

    public func register(_ producer: Task<Void, Never>) -> UUID {
        let id = UUID()
        let cancelNow = lock.withLock {
            guard !stopped else { return true }
            producers[id] = producer
            return false
        }
        if cancelNow { producer.cancel() }
        return id
    }

    public func remove(_ id: UUID) {
        _ = lock.withLock { producers.removeValue(forKey: id) }
    }

    public func cancel() {
        let running = lock.withLock {
            stopped = true
            let running = producers
            producers.removeAll()
            return running
        }
        for task in running.values { task.cancel() }
    }
}
