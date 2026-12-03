import Foundation

public enum SchedulerEvent: Sendable {
    case snapshotChanged(SchedulerSnapshot)      // 全量快照（UI 首选，简单可靠）
    case jobProgress(jobID: UUID, stage: RenewalStage, progress: Double)
    case notice(Notice)
    case toast(String)                           // 轻量提示，UI 自行本地化包装
    case environmentChanged(EnvironmentReport)   // 可选，低频
}
