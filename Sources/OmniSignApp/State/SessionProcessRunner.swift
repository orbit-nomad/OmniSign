import Foundation
import OmniSignCore

/// Owns subprocesses even when a Core service coalesces callers in its own Task.
actor SessionProcessRunner: ProcessRunning {
    private let runner = LiveProcessRunner()
    private var commands: [UUID: Task<CommandResult, any Error>] = [:]
    private var closed = false

    func run(_ command: Command) async throws -> CommandResult {
        try Task.checkCancellation()
        guard !closed else { throw CancellationError() }
        let id = UUID()
        let task = Task { [runner] in try await runner.run(command) }
        commands[id] = task
        defer { commands.removeValue(forKey: id) }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    func close() async {
        closed = true
        let pending = commands.values
        for task in pending { task.cancel() }
        for task in pending { _ = await task.result }
    }
}
