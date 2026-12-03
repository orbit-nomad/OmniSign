# OmniSignCore backend audit

Reviewed the Swift 6 core and regression suite against the earlier DeepSeek review. The checkout already handled scheduler shutdown and lock release, connected-device unlock recovery, manual supersession of blocked jobs, per-device expiration fallback, wired discovery, and the quota diagnostic.

| Area | Changes |
| --- | --- |
| Snapshot durability | Policy, jobs, and scheduler state now commit together in `state.json`. Legacy `settings.json` and `jobs.json` are fallback inputs. Writes use atomic staging, private permissions, a file flush before rename, and a directory sync after rename. Scheduler writes run in commit order and drain before releasing the instance lock. |
| Retention and scheduling | Devices missing from successful discovery for 30 days retire with their jobs and per-device expirations. Devices with running work stay until that work completes. Routine history retains 200 terminal jobs, plus current work and the latest failure or cancellation needed for a tracked placement. Discovery is shared across overlapping evaluations. Retry tasks wait for absolute deadlines and look up jobs again after suspension. Batched enqueueing and indexed candidate selection avoid repeated history scans. No separate core log rotation path exists. |
| Quota | The ledger persists App ID reservations before provisioning and converts them to creation records after a successful provisioning build. Failed and cancelled builds release their execution token. Unresolved crash reservations count for at most seven days from reservation. The ledger deduplicates bundle IDs and fails closed on corruption. Cached profiles only bypass the new-ID check when their bundle and team match and the profile is still valid. Device inventory ages out after 30 days during subsequent quota updates. |
| Processes and diagnostics | The live runner spools stdout and stderr to separate files, caps returned bytes, and sends TERM then KILL to the command group on interruption. It waits for the direct child to exit. The network probe times out after two seconds with an unknown result. Environment probes are coalesced and use bounded subprocess timeouts. The cache lifetime starts at completion, and cancellation of the last caller cancels its probe. |
| Error handling | Error code `-1000` requires developer-account domain context. Developer-mode and connectivity failures require specific wording. Unclassified provisioning and verification failures keep their stage and retry category. Watch companion discovery also accepts hardware UDIDs. |

Provisioning accounting is a local estimate. A managed build can create an App ID before it returns a failure, and the external account and local ledger cannot commit as one transaction. Process-group cleanup covers descendants that remain in the command group. Output capture bounds memory while the spool files can grow for the lifetime of a command.

The existing default of six attempts still allows five retry waits. The 32-minute delay applies when policy permits a seventh attempt. Health aggregation retains the existing `HealthLevel` ordering and call sites.

## Verification

- `swift build` succeeded.
- `swift test -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing` passed 148 tests across 13 suites.
- Both commands reported zero project Swift compiler warnings. The local linker reported missing Command Line Tools search paths under `/Library/Developer/CommandLineTools/Developer`.
- `git diff --check` passed. The core imports neither AppKit nor SwiftUI. Real subprocess tests covered cancellation, timeout, and large output. Xcode provisioning and device installation used replayed fixtures.
