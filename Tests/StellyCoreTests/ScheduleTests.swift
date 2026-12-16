import Foundation
import Testing
@testable import StellyCore

private var brussels: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Brussels")!
    return calendar
}

private func date(_ day: Int, _ hour: Int, _ minute: Int = 0, month: Int = 12, year: Int = 2026) -> Date {
    brussels.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
}

private func scheduled(_ schedule: Schedule?) -> BackupTask {
    var task = makeTask(sources: ["/a"])
    task.schedule = schedule
    return task
}

private func attempt(_ task: BackupTask, _ status: RunStatus, _ start: Date) -> RunRecord {
    RunRecord(taskID: task.id, taskName: task.name, trigger: "planning", start: start, status: status)
}

private func due(_ task: BackupTask, _ records: [RunRecord], _ now: Date) -> Bool {
    isDue(task, records: records, now: now, calendar: brussels)
}

@Test func deliveryOneConfigStillLoads() throws {
    let dir = try tempDir()
    try Data("""
    [{"id":"7D2EB2EC-B114-472C-A72F-F2B6675E4329","name":"Recette","sources":["/a"],"excludes":[],
    "destination":{"volumeUUID":"U","volumeName":"V","folder":"F"},
    "retention":{"daily":7,"weekly":4,"monthly":12},"recoveryExported":true,"lastSuccess":819113747.0}]
    """.utf8).write(to: dir.appending(path: "tasks.json"))
    let task = try #require(try ConfigStore(directory: dir).load().first)
    #expect(task.schedule == nil && task.runOnConnect == nil && task.lastCheck == nil)
    #expect(task.recoveryExported)
}

@Test func noScheduleIsNeverDue() {
    #expect(!due(scheduled(nil), [], date(10, 12)))
}

@Test func dailyDueOnceAfterSleepingThreeDays() {
    let task = scheduled(.daily(hour: 9, minute: 0))
    let old = attempt(task, .success, date(10, 9))
    #expect(due(task, [old], date(13, 15)))
    #expect(!due(task, [old, attempt(task, .success, date(13, 15))], date(13, 16)))
}

@Test func notDueBeforeTheHour() {
    let task = scheduled(.daily(hour: 9, minute: 0))
    let yesterday = [attempt(task, .success, date(10, 9, 1))]
    #expect(!due(task, yesterday, date(11, 8, 59)))
    #expect(due(task, yesterday, date(11, 9)))
}

@Test func failedAttemptRetriesAfterOneHourNotBefore() {
    let task = scheduled(.daily(hour: 9, minute: 0))
    for status in [RunStatus.failed, .interrupted] {
        let records = [attempt(task, status, date(10, 9))]
        #expect(!due(task, records, date(10, 9, 59)))
        #expect(due(task, records, date(10, 10)))
    }
}

@Test func partialIsNotRetriedUntilNextOccurrence() {
    let task = scheduled(.daily(hour: 9, minute: 0))
    let records = [attempt(task, .partial, date(10, 9))]
    #expect(!due(task, records, date(10, 20)))
    #expect(due(task, records, date(11, 9)))
}

@Test func everyHoursCountsFromTheLastAttempt() {
    let task = scheduled(.everyHours(4))
    #expect(due(task, [], date(10, 9)))
    let records = [attempt(task, .success, date(10, 9))]
    #expect(!due(task, records, date(10, 12, 59)))
    #expect(due(task, records, date(10, 13)))
}

@Test func springForwardStillRunsOnce() {
    // 2027-03-28: clocks in Brussels jump from 02:00 to 03:00, so 02:30 does not exist.
    let task = scheduled(.daily(hour: 2, minute: 30))
    let before = attempt(task, .success, date(27, 2, 30, month: 3, year: 2027))
    let noon = date(28, 12, month: 3, year: 2027)
    #expect(due(task, [before], noon))
    let ran = attempt(task, .success, date(28, 3, 5, month: 3, year: 2027))
    #expect(!due(task, [before, ran], noon))
}

@Test func weeklyHonoursWeekday() {
    // 2026-12-14 is a Monday (weekday 2).
    let task = scheduled(.weekly(weekday: 2, hour: 9, minute: 0))
    let records = [attempt(task, .success, date(14, 9))]
    #expect(!due(task, records, date(20, 23)))
    #expect(due(task, records, date(21, 9)))
}

@Test func repeatedFailuresBackOffToOnceADay() {
    let task = scheduled(.everyHours(1))
    let records = [8, 9, 10].map { attempt(task, .failed, date(10, $0)) }
    #expect(!due(task, records, date(10, 12)))
    #expect(due(task, records, date(11, 10)))
}
