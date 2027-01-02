import Foundation
import Testing
@testable import OmniSignCore

struct ProjectHistoryTests {
    @Test("Only projects with recorded sources can offer Git revisions")
    func revisionAvailability() async throws {
        let folder = try TempDirectory()
        defer { folder.remove() }
        let project = try folder.makeDirectory("Demo.xcodeproj")
        let reader = ProjectSource()
        let outside = await reader.history(project: project)
        #expect(outside.state == .unavailable)
        #expect(BuildSource.allCases.filter { outside.supports($0) } == [.workingCopy, .snapshot])
        #expect(try await reader.resolve(project: project, source: .workingCopy, ref: "") == nil)
        try await git(["init", "-b", "main"], in: folder.url)
        let empty = await reader.history(project: project)
        #expect(empty.state == .empty)
        #expect(!empty.supports(.commit))
        try await git(["commit", "--allow-empty", "-m", "Unrelated project"], in: folder.url)
        let untracked = await reader.history(project: project)
        #expect(untracked.state == .untracked)
        #expect(!untracked.supports(.branch))
    }

    @Test("Commit picker preserves equal versions, scheme configuration and Unicode commit subjects")
    func revisionPicker() async throws {
        let folder = try TempDirectory()
        defer { folder.remove() }
        let project = try folder.makeDirectory("Sub folder/Demo Project.xcodeproj")
        let schemes = try folder.makeDirectory("Sub folder/Demo Project.xcodeproj/xcshareddata/xcschemes")
        try """
        <Scheme><LaunchAction buildConfiguration="Production"><BuildableProductRunnable>
            <BuildableReference BlueprintIdentifier="PHONE"/>
        </BuildableProductRunnable></LaunchAction></Scheme>
        """.write(to: schemes.appendingPathComponent("Demo.xcscheme"), atomically: true, encoding: .utf8)
        try """
        { "configurations":["Debug","Production",],
          "build-settings":{"CURRENT_PROJECT_VERSION[config=Production]":"2","CURRENT_PROJECT_VERSION[config=Debug]":"3"},
          "targets":[{"id":"WATCH","build-settings":{"MARKETING_VERSION":"9.9"}},
                     {"id":"PHONE","build-settings":{"MARKETING_VERSION":"1.0",}},], }
        """.write(to: project.appendingPathComponent("project.xcproj"), atomically: true, encoding: .utf8)
        try await git(["init", "-b", "main"], in: folder.url)
        try await git(["add", "-f", "."], in: folder.url)
        try await git(["commit", "-m", "Original"], in: folder.url)
        let reader = ProjectSource()
        let first = try await reader.currentCommit(project: project)
        let history = await reader.history(project: project)
        #expect(history.supports(.commit))
        #expect(history.supports(.branch))
        #expect(!history.supports(.tag))
        #expect(history.choices(preserving: .workingCopy) == [.workingCopy, .branch, .commit, .snapshot])
        #expect(history.choices(preserving: .tag).contains(.tag))
        try await git(["tag", "app/1.0"], in: folder.url)
        try await git(["commit", "--allow-empty", "-m", "Città · correzione | 🟢"], in: folder.url)
        let latest = try await reader.currentCommit(project: project)
        let updated = await reader.history(project: project)
        #expect(updated.tags == ["app/1.0"])
        #expect(updated.choices(preserving: .workingCopy).contains(.tag))
        let rows = try await reader.revisions(project: project, scheme: "Demo", configuration: "Production", offset: 0, limit: 30)
        #expect(rows.map(\.id) == [latest, first])
        #expect(rows.first?.subject == "Città · correzione | 🟢")
        #expect(rows.compactMap { $0.version?.title } == ["1.0 (2)", "1.0 (2)"])
        let second = try await reader.revisions(project: project, scheme: "Demo", configuration: "Debug", offset: 1, limit: 1)
        #expect(second.first?.id == first)
        #expect(second.first?.version?.title == "1.0 (3)")
        let unknown = try await reader.revisions(project: project, scheme: "Demo", configuration: "Beta", offset: 0, limit: 1)
        #expect(unknown.first?.version == nil)
    }

    @Test("Classic project version hints use the target's configuration and skip unresolved variables")
    func classicVersion() throws {
        let data = Data("""
        { rootObject = PROJECT; objects = {
            PROJECT = { buildConfigurationList = GLOBAL; };
            GLOBAL = { buildConfigurations = ( BASE, ); };
            BASE = { name = Release; buildSettings = { CURRENT_PROJECT_VERSION = 7; }; };
            HOST = { buildConfigurationList = LOCAL; };
            LOCAL = { buildConfigurations = ( PRO, DEV, ); };
            PRO = { name = Release; buildSettings = { MARKETING_VERSION = 1.5; }; };
            DEV = { name = Debug; buildSettings = { MARKETING_VERSION = "$(VAR)"; }; };
        }; }
        """.utf8)
        #expect(AppVersion.preview(data, modern: false, target: "HOST", configuration: "Release")?.title == "1.5 (7)")
        #expect(AppVersion.preview(data, modern: false, target: "HOST", configuration: "Debug") == nil)
    }

    @Test("Uncommitted edits stay local and a moved tag is rejected")
    func pinnedRelease() async throws {
        let folder = try TempDirectory()
        defer { folder.remove() }
        let root = try folder.makeDirectory("repo")
        let project = try folder.makeDirectory("repo/Project.xcodeproj")
        let file = project.appendingPathComponent("project.pbxproj")
        let scratch = try folder.makeDirectory("build")
        try await git(["init", "-b", "main"], in: root)
        try "released".write(to: file, atomically: true, encoding: .utf8)
        try await git(["add", "-f", "."], in: root)
        try await git(["commit", "-m", "Released"], in: root)
        try await git(["tag", "stable"], in: root)
        let reader = ProjectSource()
        let pin = try await reader.resolve(project: project, source: .tag, ref: "stable")
        #expect(try await reader.currentCommit(project: project) == pin)
        #expect(try await reader.refs(project: project, source: .tag) == ["stable"])
        #expect(try await reader.refs(project: project, source: .branch) == ["main"])
        let target = BuildRevision(source: .tag, reference: "stable", pinnedCommit: pin)
        try "current".write(to: file, atomically: true, encoding: .utf8)
        let copy = try await reader.prepare(project, target: target, scratch: scratch)
        #expect(try String(contentsOf: copy.appendingPathComponent("project.pbxproj"), encoding: .utf8) == "released")
        #expect(try String(contentsOf: file, encoding: .utf8) == "current")
        try await git(["commit", "-am", "Moved"], in: root)
        try await git(["tag", "-f", "stable"], in: root)
        let fresh = try folder.makeDirectory("next-build")
        await #expect(throws: RenewalError.self) { try await reader.prepare(project, target: target, scratch: fresh) }

        let revision = try #require(pin)
        let fixed = BuildRevision(source: .commit, reference: revision, pinnedCommit: revision)
        let pinned = try await reader.prepare(project, target: fixed, scratch: fresh)
        #expect(try String(contentsOf: pinned.appendingPathComponent("project.pbxproj"), encoding: .utf8) == "released")
        #expect(try String(contentsOf: file, encoding: .utf8) == "current")
    }

    private func git(_ args: [String], in root: URL) async throws {
        let result = try await LiveProcessRunner().run(Command(executable: URL(fileURLWithPath: "/usr/bin/git"),
            arguments: ["-C", root.path, "-c", "core.hooksPath=/dev/null", "-c", "user.name=Demo",
                        "-c", "user.email=demo@example.invalid", "-c", "commit.gpgsign=false",
                        "-c", "tag.gpgsign=false"] + args))
        try #require(result.exitCode == 0)
    }
}
