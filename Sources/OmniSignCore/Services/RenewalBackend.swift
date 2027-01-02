import Foundation

public protocol RenewalBackend: DeviceProviding {
    var isDemo: Bool { get }
    var preferredClock: (any ClockProtocol)? { get }
    func inspect(_ app: SignedApp, devices: [ManagedDevice]) async -> SignedApp
    func probe() async -> EnvironmentReport
    func renew(_ job: RenewalJob, app: SignedApp, device: ManagedDevice,
               progress: @escaping @Sendable (RenewalStage, Double) -> Void) async throws -> RenewalOutcome
    func cancel(jobID: UUID) async
    func initialSnapshot() async -> SchedulerSnapshot?
}

public extension RenewalBackend {
    func inspect(_ app: SignedApp, devices: [ManagedDevice]) async -> SignedApp { app }
    var preferredClock: (any ClockProtocol)? { nil }
    func cancel(jobID: UUID) async {}
    func initialSnapshot() async -> SchedulerSnapshot? { nil }
}

public struct LiveRenewalBackend: RenewalBackend {
    public let isDemo = false
    private let inspector: EnvironmentInspector
    let discovery: DeviceDiscoveryService
    private let pipeline: SigningPipeline

    public init(inspector: EnvironmentInspector, discovery: DeviceDiscoveryService, pipeline: SigningPipeline) {
        self.inspector = inspector
        self.discovery = discovery
        self.pipeline = pipeline
    }

    public func inspect(_ app: SignedApp, devices: [ManagedDevice]) async -> SignedApp {
        await pipeline.inspect(app, devices: devices)
    }

    func recoverProfiles() async throws { try await pipeline.recoverProfiles() }

    public func probe() async -> EnvironmentReport { await inspector.inspect() }
    public func discoverDevices() async throws -> [ManagedDevice] { try await discovery.discover() }

    public func renew(_ job: RenewalJob, app: SignedApp, device: ManagedDevice,
                      progress: @escaping @Sendable (RenewalStage, Double) -> Void) async throws -> RenewalOutcome {
        try await pipeline.renew(job, app: app, device: device, progress: progress)
    }

    public func cancel(jobID: UUID) async { await pipeline.cancel(jobID: jobID) }
}
