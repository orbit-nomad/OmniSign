import Foundation

/// Xcode projects look like files in Finder, but both formats are directories on disk.
public enum ProjectSelection {
    static func descriptors(for project: URL) -> [String] {
        switch project.pathExtension.lowercased() {
        case "xcodeproj": ["project.xcproj", "project.pbxproj"]
        case "xcworkspace": ["contents.xcworkspacedata"]
        default: []
        }
    }

    public static func isProject(_ url: URL) -> Bool {
        descriptors(for: url).contains { name in
            let file = url.appendingPathComponent(name)
            return (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }
    }

    public static func candidates(at input: URL) throws -> [URL] {
        guard input.isFileURL else { return [] }
        let url = input.standardizedFileURL.resolvingSymlinksInPath()
        if isProject(url) { return [url] }
        let parent = url.deletingLastPathComponent()
        if descriptors(for: parent).contains(url.lastPathComponent), isProject(parent) { return [parent] }
        guard descriptors(for: url).isEmpty,
              (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return [] }
        return try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey],
                                                          options: .skipsHiddenFiles)
            .filter { isProject($0) }
            .map { $0.standardizedFileURL.resolvingSymlinksInPath() }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }
}
