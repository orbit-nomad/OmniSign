import Foundation

public struct XcodeProjectSettings: Sendable {
    private let runner: any ProcessRunning

    public init(runner: any ProcessRunning = LiveProcessRunner()) {
        self.runner = runner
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

    public struct BuildSettings: Sendable, Equatable {
        public let bundle: String
        public let team: String
        public let product: String
        public let displayName: String
        public let watch: String?
    }

    public func settings(project url: URL, scheme: String, configuration: String) async throws -> BuildSettings {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: scratch) }
        guard !scheme.isEmpty, !configuration.isEmpty, !scheme.hasPrefix("-"), !configuration.hasPrefix("-") else {
            throw RenewalError.configurationInvalid("Scheme")
        }
        let args = [url.pathExtension == "xcworkspace" ? "-workspace" : "-project", url.path,
                    "-scheme", scheme, "-configuration", configuration, "-showBuildSettings", "-json",
                    "-destination", "generic/platform=iOS", "-derivedDataPath", scratch.appendingPathComponent("Build").path]
        let reply = try await runner.run(Command(executable: URL(fileURLWithPath: "/usr/bin/xcodebuild"),
            arguments: args, timeout: .seconds(120), stdoutLimit: 16_777_216))
        guard reply.exitCode == 0, let rows = try JSONSerialization.jsonObject(with: reply.stdout) as? [[String:Any]]
        else { throw RenewalError.schemeNotFound(scheme) }
        let settings = rows.compactMap { $0["buildSettings"] as? [String:Any] }
        let hosts = settings.filter { $0["PLATFORM_NAME"] as? String == "iphoneos" &&
            ($0["FULL_PRODUCT_NAME"] as? String)?.hasSuffix(".app") == true }
        guard hosts.count == 1, let host = hosts.first,
              let bundle = host["PRODUCT_BUNDLE_IDENTIFIER"] as? String,
              let team = host["DEVELOPMENT_TEAM"] as? String, !team.isEmpty,
              let product = host["FULL_PRODUCT_NAME"] as? String else {
            throw RenewalError.configurationInvalid("请选择已配置签名团队的 iOS App Scheme。")
        }
        let display = (host["INFOPLIST_KEY_CFBundleDisplayName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        var watch = Self.companion(in: settings, for: bundle, team: team)
        // A scheme often reports just its primary target. Never guess a Watch ID from a suffix.
        if watch == nil, url.pathExtension == "xcodeproj" {
            let args = ["-project", url.path, "-alltargets", "-configuration", configuration,
                        "-showBuildSettings", "-json", "-disableAutomaticPackageResolution"]
            if let result = try? await runner.run(Command(executable: URL(fileURLWithPath: "/usr/bin/xcodebuild"),
                    arguments: args, timeout: .seconds(60), stdoutLimit: 16_777_216)), result.exitCode == 0,
               let rows = try? JSONSerialization.jsonObject(with: result.stdout) as? [[String:Any]] {
                watch = Self.companion(in: rows.compactMap { $0["buildSettings"] as? [String:Any] }, for: bundle, team: team)
            }
        }
        try Task.checkCancellation()
        return BuildSettings(bundle: bundle, team: team, product: product,
                             displayName: display ?? String(product.dropLast(4)), watch: watch)
    }

    private static func companion(in rows: [[String:Any]], for bundle: String, team: String) -> String? {
        let matches = Set(rows.compactMap { target -> String? in
            guard target["PLATFORM_NAME"] as? String == "watchos",
                  target["DEVELOPMENT_TEAM"] as? String == team,
                  (target["FULL_PRODUCT_NAME"] as? String)?.hasSuffix(".app") == true,
                  target["INFOPLIST_KEY_WKCompanionAppBundleIdentifier"] as? String == bundle,
                  let id = target["PRODUCT_BUNDLE_IDENTIFIER"] as? String,
                  id.hasPrefix(bundle + ".") else { return nil }
            return id
        })
        return matches.count == 1 ? matches.first : nil
    }
}
