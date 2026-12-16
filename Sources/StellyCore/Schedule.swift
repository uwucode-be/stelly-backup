import Foundation

public enum Schedule: Codable, Equatable, Sendable {
    case everyHours(Int)
    case daily(hour: Int, minute: Int)
    /// `weekday` as in `Calendar`: 1 is Sunday.
    case weekly(weekday: Int, hour: Int, minute: Int)
}

/// Whether the schedule calls for a run now. A missed run is caught up once, however many
/// were missed; a failed or interrupted one is retried after an hour, then daily.
public func isDue(_ task: BackupTask, records: [RunRecord], now: Date, calendar: Calendar) -> Bool {
    guard let schedule = task.schedule else { return false }
    let history = records.filter { $0.taskID == task.id }.sorted { $0.start > $1.start }
    guard let last = history.first else { return true }
    let failures = history.prefix { $0.status == .failed || $0.status == .interrupted }.count
    if failures > 0 {
        // Three in a row is not a passing problem: stop hammering the disk.
        return now.timeIntervalSince(last.start) >= (failures >= 3 ? 86400 : 3600)
    }
    let wanted: DateComponents
    switch schedule {
    case .everyHours(let hours):
        return now.timeIntervalSince(last.start) >= Double(max(hours, 1)) * 3600
    case .daily(let hour, let minute):
        wanted = DateComponents(hour: hour, minute: minute)
    case .weekly(let weekday, let hour, let minute):
        wanted = DateComponents(hour: hour, minute: minute, weekday: weekday)
    }
    guard let occurrence = calendar.nextDate(
        after: now + 1, matching: wanted, matchingPolicy: .nextTime, direction: .backward)
    else { return false }
    return last.start < occurrence
}
