import OmniSignCore
import SwiftUI

struct RevisionPicker: View {
    let project: URL
    let scheme: String
    let configuration: String
    let history: ProjectSource.History
    let source: BuildSource
    let reference: String
    let choose: (String, ProjectSource.Revision?) -> Void

    @Environment(\.dismiss) private var dismiss
    @ViewState private var query = ""
    @ViewState private var version: AppVersion?
    @ViewState private var revisions: [ProjectSource.Revision] = []
    @ViewState private var offset = 0
    @ViewState private var hasMore = false
    @ViewState private var busy = false
    @ViewState private var failed = false
    private let pageSize = 30

    private var versions: [AppVersion] {
        var seen = Set<AppVersion>()
        return revisions.compactMap(\.version).filter { seen.insert($0).inserted }
    }

    private var matches: [ProjectSource.Revision] {
        revisions.filter { item in
            (version == nil || item.version == version) && (query.isEmpty ||
                [item.id, item.subject, item.date, item.version?.title ?? ""].contains { $0.localizedCaseInsensitiveContains(query) })
        }
    }

    private var refs: [String] {
        (source == .branch ? history.branches : history.tags).filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(source == .commit ? "提交或 App 版本" : source.title)
                .font(.title2.bold())
            HStack {
                TextField(source == .commit ? "提交信息、哈希值、日期或版本" :
                          "按名称搜索", text: $query)
                    .textFieldStyle(.roundedBorder)
                if !versions.isEmpty {
                    Picker("版本", selection: $version) {
                        Text("所有版本").tag(nil as AppVersion?)
                        ForEach(versions, id: \.self) { Text($0.title).tag(Optional($0)) }
                    }.labelsHidden().fixedSize()
                }
            }
            List {
                if source == .commit {
                    ForEach(matches) { item in
                        Button {
                            choose(item.id, item)
                            dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(item.subject.isEmpty ? "无提交信息" : item.subject)
                                        .font(.headline).lineLimit(2)
                                    Spacer()
                                    if item.id == reference { Image(systemName: "checkmark") }
                                }
                                HStack {
                                    Text(String(item.id.prefix(9))).font(OS.Font.mono)
                                    Text(item.date)
                                    Spacer()
                                    if let number = item.version { Text(number.title).monospacedDigit() }
                                }.foregroundStyle(.secondary)
                            }.padding(.vertical, 4).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                } else {
                    ForEach(refs, id: \.self) { name in
                        Button {
                            choose(name, nil)
                            dismiss()
                        } label: {
                            HStack {
                                Text(name)
                                Spacer()
                                if name == reference { Image(systemName: "checkmark") }
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
            .listStyle(.bordered)
            .overlay {
                if !busy && !failed && (source == .commit ? matches.isEmpty : refs.isEmpty) {
                    Text("列表中没有匹配项").foregroundStyle(.secondary)
                }
            }
            if source == .commit && !versions.isEmpty {
                Text("版本和构建号来自项目。读取设置时，Xcode 会核对所选版本。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                if busy { ProgressView().controlSize(.small) }
                if failed {
                    Text("无法读取提交历史。").foregroundStyle(.red)
                    Button("重试") { failed = false }
                } else if hasMore && !busy {
                    Button("加载更早的提交") { offset += pageSize }
                }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding()
        .frame(width: 520, height: 445)
        .task(id: failed ? -1 : offset) {
            guard source == .commit, !failed else { return }
            busy = true
            defer { busy = false }
            do {
                let page = try await ProjectSource().revisions(project: project, scheme: scheme, configuration: configuration,
                                                               offset: offset, limit: pageSize + 1)
                try Task.checkCancellation()
                hasMore = page.count > pageSize
                let existing = Set(revisions.map(\.id))
                revisions += page.prefix(pageSize).filter { !existing.contains($0.id) }
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }
}
