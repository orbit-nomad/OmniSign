import Foundation

public enum ErrorClassifier {
    public static func classify(stderr: String, exitCode: Int32) -> RenewalError {
        classify(stderr: stderr, exitCode: exitCode, stage: nil)
    }

    static func classify(stderr: String, exitCode: Int32, stage: RenewalStage?) -> RenewalError {
        let message = stderr.lowercased()
        let rules: [([String], RenewalError)] = [
            (["authentication failed", "invalid credentials", "session expired", "session has expired",
              "unable to authenticate", "two-factor authentication failed", "2fa required"], .authRequired),
            (["maximum number of app ids", "provisioning quota exceeded", "app id quota exceeded",
              "limit of 10 app ids"], .quotaExceeded),
            (["maximum number of apps", "maximum number of installed apps",
              "limited to 3 apps", "limited to three apps"], .appLimitReached),
            (["developer mode is disabled", "developer mode is not enabled", "enable developer mode",
              "developer mode is required"], .developerModeDisabled),
            (["device is locked", "device locked while", "unlock your device", "device is passcode locked"], .deviceLocked),
            (["unable to connect to the device", "unable to connect to device", "timed out while contacting the device",
              "device is not reachable", "device not found"], .deviceUnreachable),
            (["does not have a valid signature", "codesign_allocate"], .codesignFailed(stderr)),
            (["contains an app extension", "bundle identifier mismatch"], .configurationInvalid(stderr)),
            (["no signing certificate", "no profiles for"], .signingFailed(stderr)),
            (["does not contain a scheme", "scheme not found"], .schemeNotFound(stderr)),
            (["unable to open project", "project does not exist", "project cannot be opened"], .projectUnreadable(stderr))
        ]
        if message.range(of: #"\bdvtdeveloperaccounterrordomain\s+(?:code\s*[:=]?\s*|error\s*[:=]?\s*)?-1000\b"#,
                         options: .regularExpression) != nil {
            return .authRequired
        }
        if (stage == nil || stage == .resolving), message.contains("the file does not exist") {
            return .projectUnreadable(stderr)
        }
        return rules.first { terms, _ in terms.contains(where: message.contains) }?.1
            ?? .unknown(message: stderr, exitCode: exitCode)
    }

    public static func notice(for error: RenewalError, jobID: UUID, now: Date = Date()) -> Notice {
        let action: Notice.Action = switch error {
        case .authRequired, .signingFailed, .codesignFailed, .projectUnreadable, .schemeNotFound: .openXcode
        case .developerModeDisabled: .openDeveloperSettings
        default: error.isRetryable ? .retryJob(jobID) : .openWorkbench
        }
        return Notice(kind: error.isBlocking ? .warning : .error, title: error.localizedHint,
                      actions: [action], dedupeKey: "renewal-\(jobID)", createdAt: now)
    }
}
