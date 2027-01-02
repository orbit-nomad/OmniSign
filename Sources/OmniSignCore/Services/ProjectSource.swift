import Foundation

/// Local refs only. A tag is pinned at selection time. A branch follows its local tip.
public struct ProjectSource: Sendable {
    private let runner: any ProcessRunning

    private let store: StateStore

    public init(runner: any ProcessRunning = LiveProcessRunner(), store: StateStore = StateStore()) {
        self.runner = runner
        self.store = store
    }

    func git(_ directory: URL, _ args: [String], limit: Int = 1_048_576) async throws -> String {
        let reply = try await runner.run(Command(executable: URL(fileURLWithPath: "/usr/bin/git"),
            arguments: ["-c", "core.hooksPath=/dev/null", "-C", directory.path] + args,
            environment: ["GIT_TERMINAL_PROMPT": "0", "GIT_NO_LAZY_FETCH": "1"], timeout: .seconds(120),
            stdoutLimit: limit))
        guard reply.exitCode == 0, !reply.wasTruncated else {
            throw RenewalError.configurationInvalid("请检查本地 Git 引用。")
        }
        return reply.output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func resolve(project: URL, source: BuildSource, ref: String) async throws -> String? {
        let folder = project.deletingLastPathComponent()
        let revision: String
        switch source {
        case .workingCopy, .snapshot: return nil
        case .branch, .tag:
            revision = (source == .branch ? "refs/heads/" : "refs/tags/") + ref
            _ = try await git(folder, ["check-ref-format", revision])
        case .commit:
            guard ref.wholeMatch(of: /[a-fA-F0-9]{7,64}/) != nil else {
                throw RenewalError.configurationInvalid("提交无效")
            }
            revision = ref
        }
        let sha = try await git(folder, ["rev-parse", "--verify", "--end-of-options", revision + "^{commit}"])
        guard sha.wholeMatch(of: /[a-f0-9]{40}|[a-f0-9]{64}/) != nil else {
            throw RenewalError.configurationInvalid("版本无效")
        }
        return sha
    }

    func prepare(_ project: URL, target: BuildRevision, scratch: URL, draft: SourceSnapshot.Draft? = nil) async throws -> URL {
        if target.source == .snapshot {
            guard let snapshot = target.snapshot else { throw RenewalError.snapshotUnavailable }
            return try snapshot.checkout(project: project, in: scratch, store: store, draft: draft)
        }
        guard target.source != .workingCopy else { return project }
        let rootPath = try await git(project.deletingLastPathComponent(), ["rev-parse", "--show-toplevel"])
        let root = URL(fileURLWithPath: rootPath).resolvingSymlinksInPath()
        let path = project.resolvingSymlinksInPath().path
        guard path.hasPrefix(root.path + "/"),
              let revision = try await resolve(project: project, source: target.source, ref: target.reference),
              target.source == .branch || target.pinnedCommit == revision else {
            throw RenewalError.configurationInvalid("固定的版本已发生变化。")
        }
        let checkout = scratch.appendingPathComponent("checkout")
        _ = try await git(root, ["clone", "--local", "--no-hardlinks", "--no-checkout", "--", root.path, checkout.path])
        _ = try await git(checkout, ["checkout", "--detach", revision])
        let copy = checkout.appendingPathComponent(String(path.dropFirst(root.path.count + 1))).resolvingSymlinksInPath()
        guard copy.path.hasPrefix(checkout.resolvingSymlinksInPath().path + "/"),
              FileManager.default.fileExists(atPath: copy.path) else {
            throw RenewalError.projectUnreadable(copy.lastPathComponent)
        }
        return copy
    }

    public struct Scheme: Sendable, Hashable {
        public let name: String
        public let configuration: String
        let targetID: String?
    }

    /// The Run action is what an Xcode user sees with ⌘R. In particular,
    /// its configuration need not be called Debug or Release.
    public static func sharedSchemes(in project: URL) -> [Scheme] {
        let dir = project.appendingPathComponent("xcshareddata/xcschemes")
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "xcscheme" }.compactMap { url -> Scheme? in
            guard let data = try? Data(contentsOf: url),
                  let xml = try? XMLDocument(data: data, options: .nodeLoadExternalEntitiesNever),
                  let launch = xml.rootElement()?.elements(forName: "LaunchAction").first,
                  let config = launch.attribute(forName: "buildConfiguration")?.stringValue, !config.isEmpty else { return nil }
            let target = launch.elements(forName: "BuildableProductRunnable").first?
                .elements(forName: "BuildableReference").first?.attribute(forName: "BlueprintIdentifier")?.stringValue
            return Scheme(name: url.deletingPathExtension().lastPathComponent, configuration: config, targetID: target)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public func currentCommit(project: URL) async throws -> String {
        let hash = try await git(project.deletingLastPathComponent(), ["rev-parse", "--verify", "HEAD^{commit}"])
        guard hash.wholeMatch(of: /[a-f0-9]{40}|[a-f0-9]{64}/) != nil else {
            throw RenewalError.configurationInvalid("提交无效")
        }
        return hash
    }

    public func refs(project: URL, source: BuildSource) async throws -> [String] {
        guard source == .branch || source == .tag else { return [] }
        let namespace = source == .tag ? "refs/tags/" : "refs/heads/"
        let values = try await git(project.deletingLastPathComponent(), ["for-each-ref", "--sort=-creatordate",
            "--format=%(refname:strip=2)", namespace])
        return values.split(separator: "\n").map(String.init)
    }
}
