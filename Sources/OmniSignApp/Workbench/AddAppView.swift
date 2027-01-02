import AppKit
import OmniSignCore
import SwiftUI

struct AddAppView: View {
    let store: RootStore
    var original: SignedApp?
    @Environment(\.dismiss) private var dismiss
    @ViewState private var project: URL?
    @ViewState private var candidates: [URL] = []
    @ViewState private var scheme = ""
    @ViewState private var configuration = ""
    @ViewState private var schemes: [XcodeProjectSettings.Scheme] = []
    @ViewState private var reading: Task<Void, Never>?
    @ViewState private var saving = false
    @ViewState private var name = ""
    @ViewState private var device: UUID?
    @ViewState private var watch: UUID?
    @ViewState private var watchBundle = ""
    @ViewState private var workout = false
    @ViewState private var automatic = false
    @ViewState private var watchViaPhone = false
    @ViewState private var settings: XcodeProjectSettings.BuildSettings?
    @ViewState private var busy = false
    @ViewState private var error = ""

    private var phones: [ManagedDevice] { store.devices.filter { $0.isPaired && $0.platform != .watch } }
    private var watches: [ManagedDevice] {
        store.devices.filter { $0.isPaired && $0.platform == .watch &&
            ($0.companionDeviceID == nil || $0.companionDeviceID == device) }
    }
    private var host: ManagedDevice? { phones.first { $0.id == device } }
    private var duplicate: Bool {
        store.snapshot.apps.contains { $0.id != original?.id && $0.bundleID == settings?.bundle &&
            $0.destination?.deviceID == device }
    }
    private var canSave: Bool {
        guard !busy,
              let settings, let host, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !duplicate, !store.isDemoMode, store.canRenew else { return false }
        if let watch {
            return host.platform == .iPhone && watches.contains { $0.id == watch } &&
                watchBundle.hasPrefix(settings.bundle + ".") && (settings.watch == nil || settings.watch == watchBundle)
        }
        return settings.watch == nil
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(original == nil ? "添加项目" : "编辑项目").font(.title2.bold())
                Spacer()
            }.padding()
            Form {
                if let settings {
                    Section {
                        LabeledContent("Scheme", value: scheme + " · " + configuration)
                        TextField("名称", text: $name)
                        LabeledContent("Bundle ID", value: settings.bundle)
                        LabeledContent("Team", value: settings.team)
                    }
                    Section {
                        Picker("设备", selection: $device) {
                            Text("选择…").tag(nil as UUID?)
                            ForEach(phones) { Text($0.name).tag(Optional($0.id)) }
                        }.onChange(of: device) { watch = nil }
                        if host?.platform == .iPhone {
                            Picker("Apple Watch", selection: $watch) {
                                Text(settings.watch == nil ? "无" : "必填").tag(nil as UUID?)
                                ForEach(watches) { Text($0.name).tag(Optional($0.id)) }
                            }
                            if watch != nil {
                                TextField("Watch Bundle ID", text: $watchBundle).disabled(settings.watch != nil)
                                Toggle("需要 HealthKit 和体能训练权限", isOn: $workout)
                            }
                        }
                        Button("扫描设备", systemImage: "antenna.radiowaves.left.and.right") { store.scan() }
                            .disabled(store.isScanning || store.isSwitching)
                    }
                    Section {
                        Toggle("自动续签", isOn: $automatic)
                        if automatic && watch != nil {
                            Toggle("由 iPhone 更新 Apple Watch 上的 App",
                                   isOn: $watchViaPhone)
                        }
                        Text("自动续签会在到期前重新构建并安装已有的 App。请仅使用可信的源代码。")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    if duplicate { Text("此设备上的这个 App 已由 OmniSign 管理。").foregroundStyle(.red) }
                } else {
                    Section {
                        LabeledContent("项目") {
                            Button(project?.lastPathComponent ?? "选取…") { chooseProject() }
                        }
                        if !candidates.isEmpty {
                            Picker("在文件夹中找到的项目", selection: Binding(
                                get: { project }, set: { if let url = $0 { selectProject(url) } }
                            )) {
                                Text("选择…").tag(nil as URL?)
                                ForEach(candidates, id: \.self) { Text($0.lastPathComponent).tag(Optional($0)) }
                            }
                        } else if project == nil {
                            Text("也可将项目或所在文件夹拖到这里。")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        HStack {
                            TextField("Scheme", text: $scheme)
                            if !schemes.isEmpty {
                                Menu("选取…") {
                                    ForEach(schemes, id: \.name) { value in
                                        Button(value.name + " · " + value.configuration) {
                                            scheme = value.name
                                            configuration = value.configuration
                                        }
                                    }
                                }.fixedSize()
                            }
                        }
                        TextField("构建配置", text: $configuration)
                    }
                    Text("Xcode 将读取此项目。请仅打开可信的项目。").foregroundStyle(.secondary)
                }
                if !error.isEmpty { Text(error).foregroundStyle(.red).textSelection(.enabled) }
            }.formStyle(.grouped).disabled(busy)
            Divider()
            HStack {
                Button("取消") {
                    reading?.cancel()
                    dismiss()
                }.keyboardShortcut(.cancelAction).disabled(saving)
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                if settings == nil {
                    Button("读取设置") { readSettings() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(busy || scheme.isEmpty || configuration.isEmpty || project == nil)
                } else {
                    Button("返回") {
                        settings = nil
                        error = ""
                    }.disabled(busy)
                    Button("保存") { save() }.disabled(!canSave).keyboardShortcut(.defaultAction)
                }
            }.padding()
        }.frame(width: 550, height: settings == nil ? 490 : 590)
        .interactiveDismissDisabled(saving)
        .onDisappear {
            reading?.cancel()
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !busy, settings == nil, urls.count == 1, let file = urls.first, file.isFileURL else { return false }
            acceptProject(file)
            return true
        }
        .onAppear {
            guard let app = original else { return }
            let url = URL(fileURLWithPath: app.projectPath)
            project = url
            schemes = XcodeProjectSettings.sharedSchemes(in: url)
            name = app.displayName
            scheme = app.scheme
            configuration = app.configuration
            guard let target = app.destination else { return }
            device = target.deviceID
            watch = target.watchID
            watchBundle = target.watchBundleID ?? ""
            workout = target.requireWorkout
            automatic = target.automatic
            watchViaPhone = target.syncWatchViaPhone
        }
    }

    private func chooseProject() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.treatsFilePackagesAsDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "选取"
        panel.message = "请选择 .xcodeproj、.xcworkspace 或其所在文件夹。"
        if panel.runModal() == .OK, let url = panel.url { acceptProject(url) }
    }

    private func acceptProject(_ url: URL) {
        do {
            let projects = try ProjectSelection.candidates(at: url)
            guard !projects.isEmpty else {
                error = "未在此处找到 Xcode 项目或工作区。"
                return
            }
            candidates = projects.count > 1 ? projects : []
            if projects.count == 1 {
                selectProject(projects[0])
            } else {
                project = nil
                schemes = []
                scheme = ""
                configuration = ""
                error = ""
            }
        } catch { self.error = error.localizedDescription }
    }

    private func selectProject(_ url: URL) {
        project = url
        schemes = XcodeProjectSettings.sharedSchemes(in: url)
        scheme = schemes.count == 1 ? schemes[0].name : ""
        configuration = schemes.count == 1 ? schemes[0].configuration : ""
        if schemes.isEmpty { scheme = url.deletingPathExtension().lastPathComponent }
        watch = nil
        watchBundle = ""
        workout = false
        automatic = false
        watchViaPhone = false
        error = ""
    }

    private func readSettings() {
        guard let project, !busy else { return }
        busy = true
        error = ""
        reading = Task {
            defer { busy = false; reading = nil }
            do {
                let reader = XcodeProjectSettings()
                let result = try await reader.settings(project: project, scheme: scheme, configuration: configuration)
                try Task.checkCancellation()
                settings = result
                if original?.bundleID != result.bundle {
                    watch = nil
                    workout = false
                    automatic = false
                    watchViaPhone = false
                    name = result.displayName
                    watchBundle = result.watch ?? ""
                } else if let bundle = result.watch { watchBundle = bundle }
            } catch { self.error = (error as? RenewalError)?.localizedHint ?? error.localizedDescription }
        }
    }

    private func save() {
        guard let project, let settings, let host, canSave else { return }
        var app = SignedApp(bundleID: settings.bundle, displayName: name,
                            projectPath: project.path, scheme: scheme, configuration: configuration,
                            platform: host.platform, teamID: settings.team, isWatchCompanion: watch != nil)
        app.destination = Destination(deviceID: host.id, watchID: watch, watchBundleID: watch == nil ? nil : watchBundle,
                                      requireWorkout: watch != nil && workout, automatic: automatic)
        if automatic && watch != nil && watchViaPhone { app.destination?.watchViaPhone = true }
        if var previous = original, previous.applyPreferences(from: app) { app = previous }
        saving = true
        busy = true
        Task {
            defer { saving = false; busy = false }
            if await store.saveApp(app, replacing: original?.id) {
                dismiss()
            } else {
                self.error = "无法保存。请返回并检查项目及正在进行的续签。"
            }
        }
    }
}
