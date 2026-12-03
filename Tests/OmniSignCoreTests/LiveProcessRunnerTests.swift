import Darwin
import Foundation
import Testing
@testable import OmniSignCore

@Suite("LiveProcessRunner")
struct LiveProcessRunnerTests {
    private let shell = URL(fileURLWithPath: "/bin/sh")

    @Test("Large stdout and stderr complete and are independently truncated")
    func capturesLargeOutputs() async throws {
        let result = try await LiveProcessRunner().run(Command(executable: shell, arguments: [
            "-c", "/bin/dd if=/dev/zero bs=65536 count=16 2>/dev/null; /bin/dd if=/dev/zero bs=65536 count=16 1>&2 2>/dev/null"
        ], timeout: .seconds(5), stdoutLimit: 4096))

        #expect(result.exitCode == 0)
        #expect(result.stdout.count == 4096)
        #expect(result.stderr.count == 4096)
        #expect(result.wasTruncated)
    }

    @Test("Cancellation and timeout kill a TERM-resistant command and its child", arguments: [true, false])
    func killsProcessGroup(cancel: Bool) async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let heartbeat = temp.url("heartbeat")
        let leader = temp.url("leader")
        let script = """
            trap '' TERM
            echo "$$" > leader
            (while :; do printf x >> heartbeat; /bin/sleep 0.02; done) &
            wait
            """
        let clock = ContinuousClock()
        let task = Task {
            try await LiveProcessRunner().run(Command(executable: shell, arguments: ["-c", script],
                                                      workingDirectory: temp.url,
                                                      timeout: cancel ? .seconds(10) : .seconds(1)))
        }
        defer { task.cancel() }
        let deadline = clock.now.advanced(by: .seconds(5))
        while !FileManager.default.fileExists(atPath: heartbeat.path), clock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let pid = try #require(Int32(String(contentsOf: leader, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)))
        defer {
            // A failed assertion should still clean up a surviving test shell.
            if getpgid(pid) == pid { kill(-pid, SIGKILL) }
        }
        if cancel { task.cancel() }
        switch await task.result {
        case .failure(let error):
            if cancel { #expect(error is CancellationError) }
            else { #expect(error as? ProcessError == .timedOut) }
        case .success: Issue.record("Expected interrupted command to throw")
        }
        #expect(kill(pid, 0) == -1)
        let previous = try Data(contentsOf: heartbeat).count
        try await Task.sleep(for: .milliseconds(100))
        #expect(try Data(contentsOf: heartbeat).count == previous)
    }
}
