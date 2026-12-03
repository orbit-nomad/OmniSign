import Foundation

public protocol ClockProtocol: Sendable {
    var now: Date { get async }
    var monotonicTime: TimeInterval { get async }
    func sleep(for duration: Duration) async throws
    func sleep(until deadline: Date) async throws
}

extension Duration {
    var timeInterval: TimeInterval {
        let parts = components
        return Double(parts.seconds) + Double(parts.attoseconds) / 1e18
    }
}

public extension ClockProtocol {
    var monotonicTime: TimeInterval { get async { ProcessInfo.processInfo.systemUptime } }

    func sleep(until deadline: Date) async throws {
        try await sleep(for: .seconds(max(0, deadline.timeIntervalSince(await now))))
    }
}

public struct SystemClock: ClockProtocol {
    public init() {}
    public var now: Date { Date() }
    public func sleep(for duration: Duration) async throws { try await Task.sleep(for: duration) }
}

public actor ManualClock: ClockProtocol {
    public private(set) var now: Date
    public private(set) var monotonicTime: TimeInterval = 0
    private struct Sleeper {
        let deadline: TimeInterval
        let continuation: CheckedContinuation<Void, any Error>
    }
    private var sleepers: [UUID: Sleeper] = [:]

    public init(now: Date = Date(timeIntervalSince1970: 0)) { self.now = now }

    public func advance(by duration: Duration) {
        let delta = max(0, duration.timeInterval)
        now.addTimeInterval(delta)
        monotonicTime += delta
        let ready = sleepers.filter { $0.value.deadline <= monotonicTime }
        for (id, _) in ready {
            sleepers.removeValue(forKey: id)?.continuation.resume()
        }
    }

    public func setNow(_ date: Date) { now = date }

    public func sleep(until deadline: Date) async throws {
        try await sleep(for: .seconds(max(0, deadline.timeIntervalSince(now))))
    }

    public func sleep(for duration: Duration) async throws {
        try Task.checkCancellation()
        guard duration > .zero else { return }
        let id = UUID()
        let deadline = monotonicTime + duration.timeInterval
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                sleepers[id] = Sleeper(deadline: deadline, continuation: continuation)
            }
        } onCancel: {
            Task { await self.cancelSleep(id) }
        }
    }

    private func cancelSleep(_ id: UUID) {
        sleepers.removeValue(forKey: id)?.continuation.resume(throwing: CancellationError())
    }
}

public struct DemoClock: ClockProtocol {
    private let base: Date
    private let start = ProcessInfo.processInfo.systemUptime
    public let speed: Double

    public init(base: Date = DemoDataProvider.scenario.simulatedNow, speed: Double = 60) {
        self.base = base
        self.speed = speed.isFinite && speed > 0 ? speed : 60
    }

    public var monotonicTime: TimeInterval { (ProcessInfo.processInfo.systemUptime - start) * speed }
    public var now: Date { base.addingTimeInterval(monotonicTime) }

    public func sleep(for duration: Duration) async throws {
        try await Task.sleep(for: .seconds(duration.timeInterval / speed))
    }
}
