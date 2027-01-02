import OmniSignCore
import SwiftUI

struct RenewalLogsView: View {
    let store: RootStore
    let search: String
    @ViewState private var filter: ActivityEntry.Kind?

    var body: some View {
        CountdownTimeline(store: store, seconds: true) { now in
            AdaptiveGlassContainer(spacing: OS.Space.m) {
                HStack(alignment: .top, spacing: OS.Space.xxl) {
                    VStack(alignment: .leading, spacing: OS.Space.m) {
                        Text("续签队列").font(OS.Font.title)
                        let queue = store.jobs.filter { job in
                            guard matching(store.appName(job.appID) + " " + store.deviceName(job.deviceID)) else { return false }
                            switch job.state {
                            case .running, .pending, .blocked, .failed: return true
                            default: return false
                            }
                        }
                        .filter { job in
                            store.jobs.first { $0.appID == job.appID && $0.deviceID == job.deviceID }?.id == job.id
                        }
                        if queue.isEmpty {
                            WorkbenchCard { Text("队列为空").foregroundStyle(.secondary) }
                        }
                        ForEach(queue) { job in
                            WorkbenchCard { RenewalJobRow(store: store, job: job, now: now) }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    VStack(alignment: .leading, spacing: OS.Space.m) {
                        Text("时间线").font(OS.Font.title)
                        Picker("筛选事件", selection: $filter) {
                            Text("全部").tag(nil as ActivityEntry.Kind?)
                            ForEach(ActivityEntry.Kind.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        let entries = store.activity.filter {
                            (filter == nil || $0.kind == filter) && matching($0.title + " " + ($0.detail ?? ""))
                        }
                        if entries.isEmpty {
                            WorkbenchCard { Text("暂无匹配事件").foregroundStyle(.secondary) }
                        }
                        let groups = Dictionary(grouping: entries) { Calendar.current.startOfDay(for: $0.date) }
                        ForEach(groups.keys.sorted(by: >), id: \.self) { date in
                            Text(date, format: .dateTime.day().month().year()).font(OS.Font.headline)
                            WorkbenchCard {
                                VStack(alignment: .leading, spacing: OS.Space.m) {
                                    ForEach(groups[date] ?? []) { ActivityRow(entry: $0) }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
        }
    }

    private func matching(_ text: String) -> Bool {
        search.isEmpty || text.localizedCaseInsensitiveContains(search)
    }
}

struct RenewalJobRow: View {
    let store: RootStore
    let job: RenewalJob
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: OS.Space.s) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: OS.Space.xxs) {
                    Text(store.appName(job.appID)).font(OS.Font.headline)
                    Text(store.deviceName(job.deviceID)).font(OS.Font.caption).foregroundStyle(.secondary)
                }
                Spacer()
                action
            }
            switch job.state {
            case .running(let stage, _, let progress):
                StageProgress(stage: stage, progress: progress)
            case .pending(let scheduled):
                Label(tr("Pending · \(Formatting.clock(scheduled))",
                         "In attesa · \(Formatting.clock(scheduled))",
                         "待执行 · \(Formatting.clock(scheduled))"), systemImage: "clock").font(OS.Font.mono)
            case .succeeded(let expiration):
                Label(tr("Valid until \(Formatting.dateTime(expiration))",
                         "Valida fino al \(Formatting.dateTime(expiration))",
                         "有效期至 \(Formatting.dateTime(expiration))"), systemImage: "checkmark.circle")
                    .font(OS.Font.caption).foregroundStyle(OS.Color.Status.healthyContrast)
            case .failed(let attempt, let error, let retry):
                Text(error.localizedHint).font(OS.Font.callout).foregroundStyle(OS.Color.Status.urgentContrast)
                if let retry {
                    Label(tr("Attempt ", "Tentativo ", "尝试次数 · ") + "\(attempt + 1) · \(retry > now ? Formatting.countdown(retry.timeIntervalSince(now)) : localized("等待执行"))",
                          systemImage: "arrow.clockwise")
                        .font(OS.Font.mono)
                }
                if let output = error.rawDetail {
                    DisclosureGroup("查看原始输出") {
                        Text(output).font(OS.Font.mono).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(OS.Space.s)
                            .background(OS.Color.Surface.inset, in: RoundedRectangle(cornerRadius: OS.Radius.s))
                    }
                    .font(OS.Font.caption)
                }
            case .blocked(let reason):
                Label(reason.title, systemImage: "exclamationmark.octagon")
                    .font(OS.Font.callout).foregroundStyle(OS.Color.Status.urgentContrast)
            case .cancelled:
                Text("已取消").font(OS.Font.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var action: some View {
        switch job.state {
        case .pending, .running:
            Button("取消") { store.cancel(job.id) }.omniGlassButton().disabled(!store.canRenew)
        case .blocked(.authRequired):
            Button("打开 Xcode") { store.openXcode() }.omniGlassButton().disabled(store.isDemoMode)
        case .blocked(.developerModeDisabled):
            Button("查看步骤") { store.perform(.openDeveloperSettings) }.omniGlassButton().disabled(store.isDemoMode)
        case .blocked(.appLimitReached):
            Button("查看设备") { store.openWorkbench(.devices, device: job.deviceID) }.omniGlassButton()
        case .failed, .blocked:
            Button("立即重试") { store.retry(job.id) }.omniGlassButton().disabled(!store.canRenew)
        default: EmptyView()
        }
    }
}

struct ActivityRow: View {
    let entry: ActivityEntry

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: OS.Space.s) {
            Image(systemName: presentation.symbol)
                .foregroundStyle(presentation.contrastColor).accessibilityHidden(true)
            Text(Formatting.clock(entry.date)).font(OS.Font.mono).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: OS.Space.xxs) {
                Text(entry.title)
                if let detail = entry.detail {
                    Text(detail).font(OS.Font.caption).foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var presentation: HealthPresentation {
        switch entry.kind {
        case .success: HealthPresentation(.healthy)
        case .failure: HealthPresentation(.failed)
        case .retry: HealthPresentation(.warning)
        case .info: HealthPresentation(.unknown)
        }
    }
}

private extension RenewalError {
    var rawDetail: String? {
        switch self {
        case .provisioningFailed(let text), .projectUnreadable(let text), .schemeNotFound(let text),
             .signingFailed(let text), .codesignFailed(let text), .configurationInvalid(let text),
             .verificationFailed(let text): text
        case .installRejected(let code, let text): "\(code) · \(text)"
        case .unknown(let text, let code): "\(code) · \(text)"
        default: nil
        }
    }
}
