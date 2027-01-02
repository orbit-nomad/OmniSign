import Foundation

extension ProjectSource {
    public struct History: Sendable {
        public enum State: Sendable { case unavailable, empty, untracked, ready }

        public let state: State
        public var branches: [String] = []
        public var tags: [String] = []

        public func choices(preserving source: BuildSource) -> [BuildSource] {
            BuildSource.allCases.filter { $0 == source || supports($0) }
        }

        public func supports(_ source: BuildSource) -> Bool {
            switch source {
            case .workingCopy, .snapshot: true
            case .branch: state == .ready && !branches.isEmpty
            case .tag: state == .ready && !tags.isEmpty
            case .commit: state == .ready
            }
        }
    }

    public func history(project: URL) async -> History {
        let directory = project.deletingLastPathComponent()
        guard (try? await git(directory, ["rev-parse", "--is-inside-work-tree"])) == "true" else {
            return History(state: .unavailable)
        }
        guard (try? await currentCommit(project: project)) != nil else { return History(state: .empty) }
        let files = ProjectSelection.descriptors(for: project)
        let paths = files.map { ":(literal)" + project.lastPathComponent + "/" + $0 }
        do {
            // Merely being inside another project's repository does not make this project reproducible.
            let latest = try await git(directory, ["log", "-1", "--format=%H", "--branches", "--tags", "HEAD", "--"] + paths)
            guard !latest.isEmpty else { return History(state: .untracked) }
            let branches = try await refs(project: project, source: .branch)
            let tags = try await refs(project: project, source: .tag)
            return History(state: .ready, branches: branches, tags: tags)
        } catch { return History(state: .unavailable) }
    }

    public struct Revision: Identifiable, Sendable {
        public let id: String
        public let date: String
        public let subject: String
        public let version: AppVersion?
    }

    public func revisions(project: URL, scheme: String, configuration: String,
                          offset: Int, limit: Int) async throws -> [Revision] {
        let directory = project.deletingLastPathComponent()
        let log = try await git(directory, ["log", "-z", "--no-show-signature", "--format=%H%x00%cs%x00%s",
            "--date-order", "--skip=\(max(0, offset))", "--max-count=\(max(1, min(100, limit)))", "--branches", "--tags", "HEAD", "--"])
        let fields = log.split(separator: "\0", omittingEmptySubsequences: false)
        let target = Self.sharedSchemes(in: project).first { $0.name == scheme }?.targetID
        var rows: [Revision] = []
        for i in stride(from: 0, to: fields.count - 2, by: 3) {
            try Task.checkCancellation()
            let hash = String(fields[i])
            guard hash.wholeMatch(of: /[a-f0-9]{40}|[a-f0-9]{64}/) != nil else { continue }
            var version: AppVersion?
            if let target, !configuration.isEmpty, project.pathExtension == "xcodeproj" {
                version = await versionAtCommit(hash, project: project, target: target, configuration: configuration)
            }
            rows.append(Revision(id: hash, date: String(fields[i + 1]), subject: String(fields[i + 2]), version: version))
        }
        return rows
    }

    /// Only read Git blobs here. Xcode is invoked once, for the revision the user explicitly selects.
    private func versionAtCommit(_ hash: String, project: URL, target: String, configuration: String) async -> AppVersion? {
        let modern = FileManager.default.fileExists(atPath: project.appendingPathComponent("project.xcproj").path)
        for file in modern ? ["project.xcproj", "project.pbxproj"] : ["project.pbxproj", "project.xcproj"] {
            let path = hash + ":./" + project.lastPathComponent + "/" + file
            guard let text = try? await git(project.deletingLastPathComponent(), ["cat-file", "blob", path],
                                            limit: 8_388_608) else { continue }
            return AppVersion.preview(Data(text.utf8), modern: file == "project.xcproj",
                                      target: target, configuration: configuration)
        }
        return nil
    }
}

public struct AppVersion: Sendable, Hashable {
    public let number: String
    public let build: String?
    public var title: String { number + (build.map { " (\($0))" } ?? "") }

    init?(settings: [String: Any]) {
        func literal(_ key: String) -> String? {
            guard let value = settings[key] as? String, !value.isEmpty, !value.contains("$") else { return nil }
            return value
        }
        guard let version = literal("MARKETING_VERSION") else { return nil }
        number = version
        build = literal("CURRENT_PROJECT_VERSION")
    }

    /// Version labels are hints. The project may also use .xcconfig files or generated values.
    static func preview(_ data: Data, modern: Bool, target id: String, configuration: String) -> Self? {
        typealias Settings = [String: Any]
        let projectSettings: Settings
        let targetSettings: Settings
        if modern {
            guard let project = try? JSONSerialization.jsonObject(with: data, options: .json5Allowed) as? Settings,
                  let configs = project["configurations"] as? [String], configs.contains(configuration),
                  let targets = project["targets"] as? [Settings],
                  let target = targets.first(where: { $0["id"] as? String == id }) else { return nil }
            projectSettings = project["build-settings"] as? Settings ?? [:]
            targetSettings = target["build-settings"] as? Settings ?? [:]
        } else {
            guard let project = try? PropertyListSerialization.propertyList(from: data, format: nil) as? Settings,
                  let objects = project["objects"] as? [String: Settings],
                  let root = project["rootObject"] as? String else { return nil }
            func settings(_ owner: String) -> Settings? {
                guard let list = objects[owner]?["buildConfigurationList"] as? String,
                      let ids = objects[list]?["buildConfigurations"] as? [String],
                      let config = ids.compactMap({ objects[$0] }).first(where: { $0["name"] as? String == configuration })
                else { return nil }
                return config["buildSettings"] as? Settings
            }
            guard let target = settings(id) else { return nil }
            targetSettings = target
            projectSettings = settings(root) ?? [:]
        }
        var values: Settings = [:]
        for key in ["MARKETING_VERSION", "CURRENT_PROJECT_VERSION"] {
            let scoped = key + "[config=" + configuration + "]"
            values[key] = targetSettings[scoped] ?? targetSettings[key] ?? projectSettings[scoped] ?? projectSettings[key]
        }
        return Self(settings: values)
    }
}
