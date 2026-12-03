import Foundation
import Testing
@testable import OmniSignCore

@Suite("ErrorClassifier")
struct ErrorClassifierTests {

    // MARK: - Classification

    @Test("xcodebuild / devicectl / codesign stderr strings map to expected errors",
          arguments: [
            // Signing certificate / profile
            ("error: No signing certificate \"Apple Development\" found", Int32(65),
             RenewalError.signingFailed("error: No signing certificate \"Apple Development\" found")),
            ("No profiles for 'com.orbitnomad.HabitLoop' were found", Int32(65),
             RenewalError.signingFailed("No profiles for 'com.orbitnomad.HabitLoop' were found")),

            // Authentication / 2FA
            ("Authentication failed. Please sign in to your Apple ID.", Int32(65), .authRequired),
            ("Invalid credentials supplied for account.", Int32(65), .authRequired),
            ("Your session has expired. Please log in again.", Int32(65), .authRequired),
            ("Error Domain=DVTDeveloperAccountErrorDomain Code=-1000", Int32(65), .authRequired),
            ("Two-factor authentication failed for this account.", Int32(65), .authRequired),
            ("Unable to authenticate with the Apple developer service.", Int32(65), .authRequired),

            // Device state
            ("Device is locked. Please unlock your device and retry.", Int32(1), .deviceLocked),
            ("The device locked while installing the app.", Int32(1), .deviceLocked),
            ("Unable to connect to the device.", Int32(1), .deviceUnreachable),
            ("The request timed out while contacting the device.", Int32(1), .deviceUnreachable),
            ("Device not found.", Int32(1), .deviceUnreachable),
            ("Developer Mode is disabled on this device.", Int32(65), .developerModeDisabled),

            // Quota / limits
            ("The maximum number of App IDs for this account has been reached.", Int32(65), .quotaExceeded),
            ("You have reached the limit of 10 App IDs in the last 7 days.", Int32(65), .quotaExceeded),
            ("Provisioning quota exceeded.", Int32(65), .quotaExceeded),
            ("The maximum number of apps for free development profiles has been reached.", Int32(65), .appLimitReached),
            ("This device has reached the maximum number of installed apps using a free provisioning profile.", Int32(65), .appLimitReached),

            // Codesign
            ("code object is not signed at all: does not have a valid signature", Int32(1),
             RenewalError.codesignFailed("code object is not signed at all: does not have a valid signature")),
            ("codesign_allocate: can't allocate memory", Int32(1),
             RenewalError.codesignFailed("codesign_allocate: can't allocate memory")),

            // Configuration / project
            ("Bundle identifier mismatch in embedded framework", Int32(65),
             RenewalError.configurationInvalid("Bundle identifier mismatch in embedded framework")),
            ("Target contains an app extension with an invalid identifier", Int32(65),
             RenewalError.configurationInvalid("Target contains an app extension with an invalid identifier")),
            ("The project does not contain a scheme named HabitLoop", Int32(65),
             RenewalError.schemeNotFound("The project does not contain a scheme named HabitLoop")),
            ("Unable to open project at /tmp/App.xcodeproj", Int32(66),
             RenewalError.projectUnreadable("Unable to open project at /tmp/App.xcodeproj")),
            ("The file does not exist.", Int32(66),
             RenewalError.projectUnreadable("The file does not exist.")),
          ])
    func errorClassification(stderr: String, exitCode: Int32, expected: RenewalError) {
        #expect(ErrorClassifier.classify(stderr: stderr, exitCode: exitCode) == expected)
    }

    @Test("Classification is case-insensitive and tolerates surrounding noise")
    func classificationIsCaseInsensitive() {
        let text = "2026-12-04 10:00:00.000 xcodebuild[42:7] ERROR: DEVICE IS LOCKED"
        #expect(ErrorClassifier.classify(stderr: text, exitCode: 1) == .deviceLocked)
    }

    @Test("Unknown stderr preserves the message and exit code")
    func unknownPreservesPayload() {
        let stderr = "something completely unexpected happened"
        let error = ErrorClassifier.classify(stderr: stderr, exitCode: 42)
        #expect(error == .unknown(message: stderr, exitCode: 42))
        #expect(error.isRetryable)
        #expect(error.blockReason == nil)
    }

    @Test("Incidental references to locking, quota, App IDs or -1000 stay unknown")
    func unrelatedErrorTerms() {
        let messages = ["The archive is locked", "The device is not locked",
                        "Disk quota exceeded", "Listed App IDs successfully",
                        "Generated temporary node -1000", "The operation failed (error -1000)",
                        "DVTDeveloperAccountErrorDomain Code=-10001", "Device Developer Mode is enabled",
                        "Unable to connect to the package repository", "Waiting for the build agent timed out"]
        for message in messages {
            #expect(ErrorClassifier.classify(stderr: message, exitCode: 1) == .unknown(message: message, exitCode: 1))
        }
    }

    @Test("Empty stderr is unknown, not a crash")
    func emptyStderrIsUnknown() {
        #expect(ErrorClassifier.classify(stderr: "", exitCode: 1)
                == .unknown(message: "", exitCode: 1))
    }

    @Test("The first matching rule wins (developer mode before generic locked)")
    func firstMatchingRuleWins() {
        let error = ErrorClassifier.classify(
            stderr: "Developer Mode is disabled and the device is locked", exitCode: 65)
        #expect(error == .developerModeDisabled)
    }

    // MARK: - Notice actionability

    @Test("Every classified error produces a Notice with an actionable action",
          arguments: [
            (RenewalError.authRequired, Notice.Kind.warning, Notice.Action.openXcode),
            (.signingFailed("x"), .error, .openXcode),
            (.codesignFailed("x"), .error, .openXcode),
            (.projectUnreadable("x"), .error, .openXcode),
            (.schemeNotFound("x"), .error, .openXcode),
            (.developerModeDisabled, .warning, .openDeveloperSettings),
            (.deviceLocked, .warning, .retryJob(UUID(uuidString: "00000000-0000-0000-0000-000000000001")!)),
            (.deviceUnreachable, .error, .retryJob(UUID(uuidString: "00000000-0000-0000-0000-000000000001")!)),
            (.quotaExceeded, .warning, .openWorkbench),
            (.appLimitReached, .warning, .openWorkbench),
            (.configurationInvalid("x"), .error, .openWorkbench),
            (.provisioningFailed("x"), .error, .retryJob(UUID(uuidString: "00000000-0000-0000-0000-000000000001")!)),
            (.installRejected(code: 1, message: "x"), .error,
             .retryJob(UUID(uuidString: "00000000-0000-0000-0000-000000000001")!)),
            (.verificationFailed("x"), .error,
             .retryJob(UUID(uuidString: "00000000-0000-0000-0000-000000000001")!)),
            (.timeout(stage: .installing), .error,
             .retryJob(UUID(uuidString: "00000000-0000-0000-0000-000000000001")!)),
            (.unknown(message: "x", exitCode: 1), .error,
             .retryJob(UUID(uuidString: "00000000-0000-0000-0000-000000000001")!)),
            (.cancelled, .error, .openWorkbench),
          ])
    func noticesAreActionable(error: RenewalError, kind: Notice.Kind, action: Notice.Action) {
        let jobID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let notice = ErrorClassifier.notice(for: error, jobID: jobID, now: now)

        #expect(notice.kind == kind)
        #expect(notice.actions == [action])
        #expect(notice.title == error.localizedHint)
        #expect(!notice.title.isEmpty)
        #expect(notice.dedupeKey == "renewal-\(jobID)")
        #expect(notice.createdAt == now)
    }

    @Test("A classified pipeline error yields a retry or settings action")
    func classifiedErrorNotice() {
        let jobID = UUID()
        for stderr in [
            "No signing certificate \"Apple Development\" found",
            "Authentication failed",
            "Device is locked",
            "Unable to connect to the device",
            "Developer Mode is disabled",
            "The maximum number of apps for free development profiles has been reached.",
            "You have reached the limit of 10 App IDs.",
            "The operation timed out.",
            "totally unknown failure",
        ] {
            let error = ErrorClassifier.classify(stderr: stderr, exitCode: 65)
            let notice = ErrorClassifier.notice(for: error, jobID: jobID)
            #expect(!notice.actions.isEmpty, "no action for \(stderr)")
            #expect(notice.dedupeKey == "renewal-\(jobID)")
        }
    }

    @Test("Notices for different jobs have different dedupe keys")
    func noticeDedupeKeysArePerJob() {
        let first = UUID()
        let second = UUID()
        let a = ErrorClassifier.notice(for: .deviceLocked, jobID: first)
        let b = ErrorClassifier.notice(for: .deviceLocked, jobID: second)
        #expect(a.dedupeKey != b.dedupeKey)
        #expect(a.kind == .warning)
        #expect(b.kind == .warning)
    }

    // MARK: - Semantic flags

    @Test("isBlocking / blockReason only apply to blocking errors",
          arguments: [
            (RenewalError.deviceLocked, BlockReason.deviceLocked),
            (.developerModeDisabled, .developerModeDisabled),
            (.authRequired, .authRequired),
            (.quotaExceeded, .quotaExceeded),
            (.appLimitReached, .appLimitReached),
            (.deviceUnreachable, nil),
            (.timeout(stage: .signing), nil),
            (.signingFailed("x"), nil),
            (.cancelled, nil),
          ] as [(RenewalError, BlockReason?)])
    func blockingSemantics(error: RenewalError, expected: BlockReason?) {
        #expect(error.blockReason == expected)
        #expect(error.isBlocking == (expected != nil))
    }

    @Test("Retryability matches the documented table",
          arguments: [
            (RenewalError.provisioningFailed("x"), true),
            (.codesignFailed("x"), true),
            (.deviceLocked, true),
            (.deviceUnreachable, true),
            (.installRejected(code: 1, message: "x"), true),
            (.verificationFailed("x"), true),
            (.timeout(stage: .installing), true),
            (.unknown(message: "x", exitCode: 1), true),
            (.projectUnreadable("x"), false),
            (.schemeNotFound("x"), false),
            (.signingFailed("x"), false),
            (.configurationInvalid("x"), false),
            (.developerModeDisabled, false),
            (.authRequired, false),
            (.quotaExceeded, false),
            (.appLimitReached, false),
            (.cancelled, false),
          ])
    func retryability(error: RenewalError, expected: Bool) {
        #expect(error.isRetryable == expected)
    }

    @Test("localizedHint is non-empty for every error case")
    func hintsAreNonEmpty() {
        let errors: [RenewalError] = [
            .provisioningFailed("x"), .projectUnreadable("x"), .schemeNotFound("x"),
            .signingFailed("x"), .codesignFailed("x"), .configurationInvalid("x"),
            .deviceLocked, .deviceUnreachable, .developerModeDisabled, .authRequired,
            .quotaExceeded, .appLimitReached, .installRejected(code: 1, message: "x"),
            .verificationFailed("x"), .timeout(stage: .provisioning), .cancelled,
            .unknown(message: "x", exitCode: 1),
        ]
        for error in errors {
            #expect(!error.localizedHint.isEmpty)
        }
    }
}
