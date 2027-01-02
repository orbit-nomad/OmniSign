import Foundation
import Testing
@testable import OmniSignCore

@Suite("Pinned sources")
struct PinnedSourceTests {
    private func project(in folder: URL, name: String = "Sample.xcodeproj", file: String = "project.xcproj") throws -> URL {
        let project = folder.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try Data("project".utf8).write(to: project.appendingPathComponent(file))
        return project
    }

    @Test("A preview is isolated, excludes caches and keys, and is discarded on cancellation")
    func preview() async throws {
        let dir = try TempDirectory()
        defer { dir.remove() }
        let store = StateStore(directory: dir.url("Managed"))
        let source = try dir.makeDirectory("My Project")
        let url = try project(in: source)
        for folder in ["Watch", "App", ".git", ".build", "DerivedData", "Sample.xcodeproj/xcuserdata"] {
            let item = try dir.makeDirectory("My Project/" + folder)
            try Data("source".utf8).write(to: item.appendingPathComponent("Main.swift"))
        }
        for file in [".env", ".env.local", "Private.p8", "developer.p12", "embedded.mobileprovision"] {
            try Data().write(to: source.appendingPathComponent(file))
        }
        let path: String
        do {
            let draft = try await SourceSnapshot.capture(project: url, store: store)
            path = draft.folder.path
            #expect(draft.snapshot.fileCount == 3)
            #expect(!FileManager.default.fileExists(atPath: draft.snapshot.directory(in: store).path))
            try Data("modified".utf8).write(to: source.appendingPathComponent("App/Main.swift"))
            let scratch = try dir.makeDirectory("preview")
            let copy = try draft.snapshot.checkout(project: url, in: scratch, store: store, draft: draft)
            let file = copy.deletingLastPathComponent().appendingPathComponent("App/Main.swift")
            #expect(try String(contentsOf: file, encoding: .utf8) == "source")
        }
        #expect(!FileManager.default.fileExists(atPath: path))
    }

    @Test("Saving and restarting uses the frozen tree after the original is removed. Replacing and removing retire only owned copies.")
    func lifecycle() async throws {
        let f = try await makeSchedulerFixture()
        await f.scheduler.start()
        let root = f.directory.appendingPathComponent("work")
        let url = try project(in: root)
        let file = root.appendingPathComponent("Test.swift")
        try Data("first".utf8).write(to: file)
        let first = try await SourceSnapshot.capture(project: url, store: f.store)
        var app = f.app
        app.projectPath = url.path
        app.revision = BuildRevision(source: .snapshot)
        app.revision?.snapshot = first.snapshot
        #expect(await f.scheduler.saveRevision(for: app, draft: first))
        try Data("second".utf8).write(to: file)
        let second = try await SourceSnapshot.capture(project: url, store: f.store)
        #expect(FileManager.default.fileExists(atPath: first.snapshot.directory(in: f.store).path))
        app.revision?.snapshot = second.snapshot
        #expect(await f.scheduler.saveRevision(for: app, draft: second))
        #expect(!FileManager.default.fileExists(atPath: first.snapshot.directory(in: f.store).path))
        await f.scheduler.stop()
        try FileManager.default.moveItem(at: root, to: f.directory.appendingPathComponent("moved"))
        let state = StateStore(directory: f.store.directory)
        let loaded = try await state.loadSnapshot()
        let target = try #require(loaded.apps.first?.revision)
        #expect(target.snapshot == second.snapshot)
        let reader = ProjectSource(store: state)
        for name in ["one", "two"] {
            let scratch = f.directory.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
            let copy = try await reader.prepare(url, target: target, scratch: scratch)
            let source = copy.deletingLastPathComponent().appendingPathComponent("Test.swift")
            #expect(try String(contentsOf: source, encoding: .utf8) == "second")
            try Data("Xcode changed the scratch build".utf8).write(to: source)
        }
        await f.scheduler.start()
        await f.scheduler.removeApp(id: app.id)
        #expect(!FileManager.default.fileExists(atPath: second.snapshot.directory(in: state).path))
        #expect(try String(contentsOf: f.directory.appendingPathComponent("moved/Test.swift"), encoding: .utf8) == "second")
        await finishScheduler(f)
    }

    @Test("A removed or altered source copy never falls back to the working tree", arguments: [false, true])
    func unavailable(_ removed: Bool) async throws {
        let dir = try TempDirectory()
        defer { dir.remove() }
        let url = try project(in: dir.url("Source"))
        let store = StateStore(directory: dir.url("Managed"))
        let draft = try await SourceSnapshot.capture(project: url, store: store)
        try draft.publish(in: store)
        if removed {
            draft.snapshot.discard(in: store)
        } else {
            try Data("other".utf8).write(to: draft.snapshot.directory(in: store).appendingPathComponent("Injected.swift"))
        }
        let target = BuildRevision(source: .snapshot, snapshot: draft.snapshot)
        let scratch = try dir.makeDirectory("Build")
        await #expect(throws: RenewalError.snapshotUnavailable) {
            try await ProjectSource(store: store).prepare(url, target: target, scratch: scratch)
        }
    }

    @Test("Escaping links and a source folder containing the managed store are rejected")
    func boundaries() async throws {
        let dir = try TempDirectory()
        defer { dir.remove() }
        let url = try project(in: dir.url("Source"))
        let storage = StateStore(directory: dir.url("Source/Managed"))
        await #expect(throws: (any Error).self) { try await SourceSnapshot.capture(project: url, store: storage) }
        let store = StateStore(directory: dir.url("Managed"))
        try Data().write(to: dir.url("External"))
        try FileManager.default.createSymbolicLink(atPath: dir.url("Source/Link").path, withDestinationPath: "../External")
        await #expect(throws: (any Error).self) { try await SourceSnapshot.capture(project: url, store: store) }
    }

    @Test("A simulated renewal builds only the saved checkout")
    func renewal() async throws {
        let f = try await makePipelineFixture()
        defer { try? FileManager.default.removeItem(at: f.directory) }
        let url = try project(in: f.directory.appendingPathComponent("work"), name: "HabitLoop.xcodeproj")
        let draft = try await SourceSnapshot.capture(project: url, store: f.store)
        try draft.publish(in: f.store)
        var app = f.app
        app.projectPath = url.path
        app.revision = BuildRevision(source: .snapshot)
        app.revision?.snapshot = draft.snapshot
        try FileManager.default.removeItem(at: url)
        await f.script.set(defaultPipelineHandler(f))
        let job = RenewalJob(appID: app.id, deviceID: f.device.id, state: .pending(scheduledAt: .now),
                             createdAt: .now, trigger: .manual)
        _ = try await f.pipeline.renew(job, app: app, device: f.device) { _,_ in }
        let builds = await f.runner.commands.filter { $0.toolName == "xcodebuild" && $0.hasArgument("-project") }
        #expect(!builds.isEmpty)
        #expect(builds.allSatisfy { $0.arguments.contains { $0.hasSuffix("/checkout/HabitLoop.xcodeproj") } })
    }
}
