import Foundation
import Testing
@testable import OmniSignCore

@Suite("Xcode project selection")
struct SourceSnapshotTests {
    private func project(in folder: URL, name: String = "Sample.xcodeproj", file: String = "project.xcproj") throws -> URL {
        let project = folder.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try Data("project".utf8).write(to: project.appendingPathComponent(file))
        return project
    }

    @Test("Project packages, the containing folder, a workspace and ambiguous folders")
    func selection() throws {
        let dir = try TempDirectory()
        defer { dir.remove() }
        let one = try project(in: dir.url)
        #expect(try ProjectSelection.candidates(at: one).map(\.path) == [one.path])
        let single = try ProjectSelection.candidates(at: dir.url).map(\.path)
        #expect(single == [one.path])
        #expect(try ProjectSelection.candidates(at: one.appendingPathComponent("project.xcproj")).map(\.path) == [one.path])
        _ = try project(in: dir.url, name: "Old.xcodeproj", file: "project.pbxproj")
        let workspace = try project(in: dir.url, name: "All.xcworkspace", file: "contents.xcworkspacedata")
        _ = try dir.makeDirectory("Bad.xcodeproj")
        #expect(try ProjectSelection.candidates(at: workspace).count == 1)
        #expect(try ProjectSelection.candidates(at: dir.url).map(\.lastPathComponent) ==
                ["All.xcworkspace", "Old.xcodeproj", "Sample.xcodeproj"])
        #expect(try ProjectSelection.candidates(at: dir.url("Bad.xcodeproj")).isEmpty)
    }
}
