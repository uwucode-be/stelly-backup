import Foundation

/// True only if every task that has sources last ran successfully, less than 7 days ago.
/// `records` are newest first.
public func isAllBackedUp(_ tasks: [BackupTask], records: [RunRecord], now: Date) -> Bool {
    let active = tasks.filter { !$0.sources.isEmpty }
    return !active.isEmpty && active.allSatisfy { task in
        guard let success = task.lastSuccess, now.timeIntervalSince(success) < 7 * 86400 else { return false }
        return records.first { $0.taskID == task.id && $0.status != .running }?.status != .failed
            && records.first { $0.taskID == task.id && $0.status != .running }?.status != .partial
            && records.first { $0.taskID == task.id && $0.status != .running }?.status != .interrupted
    }
}
