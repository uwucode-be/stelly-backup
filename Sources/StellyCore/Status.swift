import Foundation

/// True only if every task with sources last ran successfully and recently enough,
/// and no disk in use has a warning. `records` are newest first.
public func isAllBackedUp(
    _ tasks: [BackupTask], records: [RunRecord], reports: [HealthReport] = [], now: Date
) -> Bool {
    let active = tasks.filter { !$0.sources.isEmpty }
    let disks = Set(active.compactMap(\.destination.diskUUID))
    if reports.contains(where: { disks.contains($0.volumeUUID) && !$0.messages.isEmpty }) { return false }
    return !active.isEmpty && active.allSatisfy { task in
        let limit = Double(task.staleAfterDays ?? 7) * 86400
        guard let success = task.lastSuccess, now.timeIntervalSince(success) < limit else { return false }
        let last = records.first { $0.taskID == task.id && $0.status != .running }?.status
        return last != .failed && last != .partial && last != .interrupted
    }
}

/// The ticked folder that already includes `path`, if any.
public func coveringFolder(_ path: String, in selection: Set<String>) -> String? {
    selection.first { $0 != path && path.hasPrefix($0 + "/") }
}
