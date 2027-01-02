import Foundation

public enum BuildSource: String, Codable, CaseIterable, Sendable {
    case workingCopy, branch, tag, commit, snapshot
    public var title: String {
        switch self {
        case .workingCopy: "工作副本"
        case .snapshot: "固定副本"
        case .branch: "本地分支"
        case .tag: "标签"
        case .commit: "提交"
        }
    }
}

public struct BuildRevision: Sendable, Codable, Hashable {
    public var source: BuildSource
    public var reference: String
    public var pinnedCommit: String?
    public var snapshot: SourceSnapshot?

    public init(source: BuildSource = .workingCopy, reference: String = "",
                pinnedCommit: String? = nil, snapshot: SourceSnapshot? = nil) {
        self.source = source
        self.reference = reference
        self.pinnedCommit = pinnedCommit
        self.snapshot = snapshot
    }
}
