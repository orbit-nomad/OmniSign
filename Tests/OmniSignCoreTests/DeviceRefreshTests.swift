import Foundation
import Testing
@testable import OmniSignCore

struct DeviceRefreshTests {
    @Test("Refresh updates connectivity without starting renewals or moving the automatic check")
    func manualRefreshOnly() async throws {
        let f = try await makeSchedulerFixture(expirationOffset: 48 * 3600)
        await f.scheduler.start()
        let before = await f.scheduler.snapshot()
        await f.clock.advance(by: .seconds(2))
        await f.backend.setOffline(true)

        try await f.scheduler.refreshStatus()
        #expect(await f.scheduler.snapshot().devices.first?.lastSeenAt == nil)
        await f.backend.setOffline(false)
        try await f.scheduler.refreshStatus()

        let after = await f.scheduler.snapshot()
        #expect(after.devices.first?.lastSeenAt != nil)
        #expect(after.lastEvaluationAt == before.lastEvaluationAt)
        #expect(after.nextEvaluationAt == before.nextEvaluationAt)
        #expect(after.jobs.isEmpty)
        #expect(await f.backend.renewCallCount == 0)
        await finishScheduler(f)
    }

    @Test("A locked phone with a closed tunnel can answer a read-only query")
    func probePairedDevice() async throws {
        let phone = makeDevice(lastSeenAt: nil)
        func reply(_ id: String) -> CommandResult {
            .success(Data(#"{"result":{"deviceIdentifier":"\#(id)","passcodeRequired":true}}"#.utf8))
        }
        let runner = FakeProcessRunner(results: [reply(phone.udid), reply("different-device")])
        let discovery = DeviceDiscoveryService(runner: runner)
        #expect(try await discovery.probe(phone))
        await #expect(throws: RenewalError.deviceUnreachable) { try await discovery.probe(phone) }
        let commands = await runner.commands
        #expect(commands.allSatisfy { $0.arguments.starts(with: ["devicectl", "device", "info", "lockState", "--device", phone.udid]) })
    }
}
