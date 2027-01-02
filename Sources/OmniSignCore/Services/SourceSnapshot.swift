import CryptoKit
import Foundation

/// Only the descriptor is persisted in state.json. The project is always built from a disposable checkout.
public struct SourceSnapshot: Codable, Hashable, Sendable {
    public let id: UUID
    public let createdAt: Date
    public let fileCount: Int
    public let byteCount: Int64
    let digest: Data

    public var title: String {
        createdAt.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened)) + " · " +
            ByteCountFormatter.string(fromByteCount: byteCount, countStyle: .file)
    }

    static func root(_ store: StateStore) -> URL {
        store.directory.appendingPathComponent("sources", isDirectory: true)
    }

    func directory(in store: StateStore) -> URL {
        Self.root(store).appendingPathComponent(id.uuidString, isDirectory: true)
    }

    func discard(in store: StateStore) {
        let root = Self.root(store)
        guard store.mode == .live,
              root.resolvingSymlinksInPath().path == store.directory.resolvingSymlinksInPath().appendingPathComponent("sources").path
        else { return }
        try? FileManager.default.removeItem(at: directory(in: store))
    }

    /// The draft is owned by the editor. Only a confirmed save moves it into the permanent location.
    public final class Draft: Sendable {
        public let snapshot: SourceSnapshot
        let folder: URL

        fileprivate init(_ snapshot: SourceSnapshot, folder: URL) {
            self.snapshot = snapshot
            self.folder = folder
        }

        deinit { try? FileManager.default.removeItem(at: folder) }

        func publish(in store: StateStore) throws {
            let final = snapshot.directory(in: store)
            guard folder.deletingLastPathComponent().standardizedFileURL.path == final.deletingLastPathComponent().standardizedFileURL.path
            else { throw RenewalError.snapshotUnavailable }
            try FileManager.default.moveItem(at: folder, to: final)
        }
    }

    public static func capture(project: URL, store: StateStore = StateStore()) async throws -> Draft {
        let manager = FileManager.default
        let project = project.resolvingSymlinksInPath()
        let source = project.deletingLastPathComponent()
        let home = manager.homeDirectoryForCurrentUser
        let root = root(store)
        let common = [home, home.appendingPathComponent("Desktop"), home.appendingPathComponent("Documents"),
                      home.appendingPathComponent("Downloads"), home.appendingPathComponent("Library"),
                      manager.temporaryDirectory, URL(fileURLWithPath: "/private/tmp")]
        guard store.mode == .live, ProjectSelection.isProject(project), source.pathComponents.count > 2,
              !common.contains(where: { $0.resolvingSymlinksInPath().path == source.path }),
              !contains(root, in: source), !contains(source, in: root) else {
            throw SnapshotFailure.unsuitableFolder
        }
        try manager.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard root.resolvingSymlinksInPath().path == store.directory.resolvingSymlinksInPath().appendingPathComponent("sources").path
        else { throw SnapshotFailure.unsuitableFolder }
        let id = UUID()
        let folder = root.appendingPathComponent(".draft-" + id.uuidString, isDirectory: true)
        do {
            var tree = SourceTree()
            try tree.copy(from: source, to: folder, capturing: true)
            guard ProjectSelection.isProject(folder.appendingPathComponent(project.lastPathComponent)) else {
                throw SnapshotFailure.unsuitableFolder
            }
            return Draft(SourceSnapshot(id: id, createdAt: Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down)), fileCount: tree.count,
                                        byteCount: tree.size, digest: Data(tree.hash.finalize())), folder: folder)
        } catch {
            try? manager.removeItem(at: folder)
            throw error
        }
    }

    func checkout(project: URL, in scratch: URL, store: StateStore, draft: Draft?) throws -> URL {
        let folder = draft?.folder ?? directory(in: store)
        let checkout = scratch.appendingPathComponent("checkout", isDirectory: true)
        guard draft == nil || draft?.snapshot == self,
              folder.resolvingSymlinksInPath().path == store.directory.resolvingSymlinksInPath()
                .appendingPathComponent("sources").appendingPathComponent(folder.lastPathComponent).path
        else { throw RenewalError.snapshotUnavailable }
        do {
            var tree = SourceTree()
            try tree.copy(from: folder, to: checkout, capturing: false)
            let result = checkout.appendingPathComponent(project.lastPathComponent)
            guard digest == Data(tree.hash.finalize()), fileCount == tree.count, byteCount == tree.size,
                  ProjectSelection.isProject(result) else { throw RenewalError.snapshotUnavailable }
            return result
        } catch is CancellationError {
            throw CancellationError()
        } catch { throw RenewalError.snapshotUnavailable }
    }

    fileprivate static func contains(_ item: URL, in folder: URL) -> Bool {
        let path = item.resolvingSymlinksInPath().standardizedFileURL.path
        let root = folder.resolvingSymlinksInPath().standardizedFileURL.path
        return path == root || path.hasPrefix(root + "/")
    }
}

private enum SnapshotFailure: LocalizedError {
    case unsuitableFolder, externalLink, specialFile

    var errorDescription: String? {
        switch self {
        case .unsuitableFolder:
            "请将项目及其源代码存放在专用文件夹中。"
        case .externalLink:
            "项目包含绝对链接或指向外部的链接。请将所有源代码保留在项目文件夹中。"
        case .specialFile:
            "文件夹中包含无法复制的文件。"
        }
    }
}

private struct SourceTree {
    private static let excluded: Set<String> = [
        ".git", ".svn", ".hg", ".build", "build", "deriveddata", "xcuserdata", ".ds_store",
        ".cache", ".trash", ".ssh", ".aws", ".gnupg", ".netrc", ".npmrc", ".env"
    ]
    private static let excludedExtensions: Set<String> = [
        "xcuserstate", "xcarchive", "ipa", "p12", "p8", "pfx", "pem", "key", "mobileprovision", "provisionprofile"
    ]
    var count = 0
    var size: Int64 = 0
    var hash = SHA256()

    mutating func copy(from source: URL, to destination: URL, capturing: Bool, relative: String = "") throws {
        let manager = FileManager.default
        let input = relative.isEmpty ? source : source.appendingPathComponent(relative)
        let output = relative.isEmpty ? destination : destination.appendingPathComponent(relative)
        try manager.createDirectory(at: output, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey]
        let files = try manager.contentsOfDirectory(at: input, includingPropertiesForKeys: Array(keys))
        for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            try Task.checkCancellation()
            let name = file.lastPathComponent
            if capturing && (Self.excluded.contains(name.lowercased()) || name.lowercased().hasPrefix(".env.") ||
                             Self.excludedExtensions.contains(file.pathExtension.lowercased())) { continue }
            let path = relative.isEmpty ? name : relative + "/" + name
            let target = output.appendingPathComponent(name)
            let info = try file.resourceValues(forKeys: keys)
            hash.update(data: Data((path + "\0").utf8))
            if info.isSymbolicLink == true {
                let link = try manager.destinationOfSymbolicLink(atPath: file.path)
                guard !link.hasPrefix("/"), SourceSnapshot.contains(file, in: source),
                      SourceSnapshot.contains(input.appendingPathComponent(link).standardizedFileURL, in: source)
                else { throw SnapshotFailure.externalLink }
                try manager.createSymbolicLink(atPath: target.path, withDestinationPath: link)
                hash.update(data: Data(("link\0" + link + "\0").utf8))
                count += 1
            } else if info.isDirectory == true {
                hash.update(data: Data("dir\0".utf8))
                try copy(from: source, to: destination, capturing: capturing, relative: path)
            } else if info.isRegularFile == true {
                try manager.copyItem(at: file, to: target)
                let handle = try FileHandle(forReadingFrom: target)
                defer { try? handle.close() }
                var content = SHA256()
                while let data = try handle.read(upToCount: 1_048_576), !data.isEmpty {
                    try Task.checkCancellation()
                    size += Int64(data.count)
                    content.update(data: data)
                }
                hash.update(data: Data((manager.isExecutableFile(atPath: target.path) ? "exec\0" : "file\0").utf8))
                hash.update(data: Data(content.finalize()))
                count += 1
            } else { throw SnapshotFailure.specialFile }
        }
    }
}
