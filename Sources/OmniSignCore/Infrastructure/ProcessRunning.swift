import Darwin
import Foundation

public struct Command: Sendable {
    public var executable: URL
    public var arguments: [String]
    public var environment: [String: String]
    public var workingDirectory: URL?
    public var timeout: Duration
    public var stdoutLimit: Int

    public init(executable: URL, arguments: [String] = [], environment: [String: String] = [:],
                workingDirectory: URL? = nil, timeout: Duration = .seconds(60), stdoutLimit: Int = 1_048_576) {
        self.executable = executable
        self.arguments = arguments
        self.environment = environment
        self.workingDirectory = workingDirectory
        self.timeout = timeout
        self.stdoutLimit = stdoutLimit
    }
}

public struct CommandResult: Sendable {
    public var exitCode: Int32
    public var stdout: Data
    public var stderr: Data
    public var duration: TimeInterval
    public var wasTruncated: Bool

    public init(exitCode: Int32 = 0, stdout: Data = Data(), stderr: Data = Data(),
                duration: TimeInterval = 0, wasTruncated: Bool = false) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
        self.duration = duration
        self.wasTruncated = wasTruncated
    }

    public var output: String { String(decoding: stdout, as: UTF8.self) }
    public var errorOutput: String { String(decoding: stderr, as: UTF8.self) }
}

public protocol ProcessRunning: Sendable {
    func run(_ command: Command) async throws -> CommandResult
}

public enum ProcessError: Error, Equatable {
    case timedOut
    case processCrashed(signal: Int32)
    case unexpectedCommand
}

public struct LiveProcessRunner: ProcessRunning {
    private let developerDirectory: String?

    public init(developerDirectory: String? = ProcessInfo.processInfo.environment["DEVELOPER_DIR"]) {
        self.developerDirectory = developerDirectory
    }

    public func run(_ command: Command) async throws -> CommandResult {
        try Task.checkCancellation()
        let directory = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                                    appropriateFor: FileManager.default.temporaryDirectory,
                                                    create: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let outURL = directory.appendingPathComponent("stdout")
        let errURL = directory.appendingPathComponent("stderr")
        try Data().write(to: outURL)
        try Data().write(to: errURL)
        let out = try FileHandle(forUpdating: outURL)
        defer { try? out.close() }
        let err = try FileHandle(forUpdating: errURL)
        defer { try? err.close() }
        let process = Process()
        process.executableURL = command.executable
        process.arguments = command.arguments
        process.currentDirectoryURL = command.workingDirectory
        var environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
                           "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
                           "LANG": "en_US.UTF-8", "LC_ALL": "en_US.UTF-8"]
        environment["DEVELOPER_DIR"] = developerDirectory
        process.environment = environment.merging(command.environment) { _, supplied in supplied }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = out
        process.standardError = err
        let clock = ContinuousClock()
        let start = clock.now
        try process.run()
        do {
            while process.isRunning {
                if start.duration(to: clock.now) >= command.timeout { throw ProcessError.timedOut }
                try await Task.sleep(for: .milliseconds(25))
            }
            try Task.checkCancellation()
        } catch {
            if process.isRunning {
                process.terminate()
                let deadline = clock.now.advanced(by: .seconds(2))
                while process.isRunning && clock.now < deadline {
                    await Task.detached { try? await Task.sleep(for: .milliseconds(25)) }.value
                }
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                process.waitUntilExit()
            }
            throw error
        }
        if process.terminationReason == .uncaughtSignal {
            throw ProcessError.processCrashed(signal: process.terminationStatus)
        }
        let limit = min(max(0, command.stdoutLimit), Int.max - 1)
        try out.seek(toOffset: 0)
        try err.seek(toOffset: 0)
        let stdout = try out.read(upToCount: limit + 1) ?? Data()
        let stderr = try err.read(upToCount: limit + 1) ?? Data()
        return CommandResult(exitCode: process.terminationStatus, stdout: Data(stdout.prefix(limit)),
                             stderr: Data(stderr.prefix(limit)), duration: start.duration(to: clock.now).timeInterval,
                             wasTruncated: stdout.count > limit || stderr.count > limit)
    }
}

public typealias SystemProcessRunner = LiveProcessRunner

public actor FakeProcessRunner: ProcessRunning {
    public private(set) var commands: [Command] = []
    private var results: [Result<CommandResult, ProcessError>]
    private let handler: (@Sendable (Command) async throws -> CommandResult)?

    public init(results: [CommandResult] = []) {
        self.results = results.map { .success($0) }
        handler = nil
    }

    public init(handler: @escaping @Sendable (Command) async throws -> CommandResult) {
        results = []
        self.handler = handler
    }

    public func enqueue(_ result: Result<CommandResult, ProcessError>) { results.append(result) }

    public func run(_ command: Command) async throws -> CommandResult {
        try Task.checkCancellation()
        commands.append(command)
        if let handler { return try await handler(command) }
        guard !results.isEmpty else { throw ProcessError.unexpectedCommand }
        return try results.removeFirst().get()
    }
}
