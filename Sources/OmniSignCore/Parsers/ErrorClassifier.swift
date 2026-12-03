import Foundation

public enum ErrorClassifier {
    public static func classify(stderr: String, exitCode: Int32) -> RenewalError {
        let message = stderr.lowercased()
        let rules: [([String], RenewalError)] = [
            (["authentication failed", "invalid credentials", "session expired", "session has expired",
              "unable to authenticate", "two-factor authentication", "2fa required"], .authRequired),
            (["maximum number of app ids", "provisioning quota exceeded", "app id quota exceeded",
              "limit of 10 app ids"], .quotaExceeded),
            (["maximum number of apps", "maximum number of installed apps",
              "limited to 3 apps", "limited to three apps"], .appLimitReached),
            (["developer mode"], .developerModeDisabled),
            (["device is locked", "device locked", "unlock your device"], .deviceLocked),
            (["unable to connect", "timed out", "not reachable", "device not found"], .deviceUnreachable),
            (["does not have a valid signature", "codesign_allocate"], .codesignFailed(stderr)),
            (["contains an app extension", "bundle identifier mismatch"], .configurationInvalid(stderr)),
            (["no signing certificate", "no profiles for"], .signingFailed(stderr)),
            (["does not contain a scheme", "scheme not found"], .schemeNotFound(stderr)),
            (["unable to open project", "does not exist", "cannot be opened"], .projectUnreadable(stderr))
        ]
        if (message.range(of: #"\berror\s*[:=]?\s*-1000\b"#, options: .regularExpression) != nil) {
            return .authRequired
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
