import Foundation
import Testing
@testable import StellyCore

private func record(_ task: BackupTask, _ status: RunStatus, _ start: Date = Date()) -> RunRecord {
    RunRecord(taskID: task.id, taskName: task.name, trigger: "planning", start: start, status: status)
}

private func report(fileSystem: CheckState = .ok, messages: [String] = []) -> HealthReport {
    HealthReport(volumeUUID: "UUID-1", date: Date(), fileSystem: fileSystem, write: .ok,
                 smart: .unavailable, freeRatio: 0.5, writeMBps: 10, messages: messages)
}

@Test func failureAndPartialNotifySuccessDoesNot() {
    let task = makeTask(sources: ["/a"])
    #expect(notices(for: .finished(record(task, .success)), task: task).isEmpty)
    for status in [RunStatus.failed, .partial, .interrupted] {
        #expect(notices(for: .finished(record(task, status)), task: task).count == 1)
    }
    #expect(notices(for: .refused(task.id, RunError.noPassword), task: task).count == 1)
    #expect(notices(for: .started(task.id), task: task).isEmpty)
}

@Test func badDiskNotifies() {
    #expect(notices(for: .health(report()), task: nil).isEmpty)
    let bad = notices(for: .health(report(fileSystem: .bad, messages: ["abîmé"])), task: nil)
    #expect(bad.count == 1)
    #expect(bad[0].body.contains("abîmé"))
}

@Test func staleAfterSevenDaysOncePerDay() {
    let now = Date()
    var task = makeTask(sources: ["/a"])
    task.lastSuccess = now - 8 * 86400
    #expect(staleNotices([task], records: [], now: now, alreadySent: [:]).count == 1)
    #expect(staleNotices([task], records: [], now: now, alreadySent: [task.id: now - 3600]).isEmpty)
    #expect(staleNotices([task], records: [], now: now, alreadySent: [task.id: now - 90000]).count == 1)
    task.lastSuccess = now - 6 * 86400
    #expect(staleNotices([task], records: [], now: now, alreadySent: [:]).isEmpty)
    task.staleAfterDays = 5
    #expect(staleNotices([task], records: [], now: now, alreadySent: [:]).count == 1)
}

@Test func neverSucceededTaskIsStaleFromItsFirstAttempt() {
    let now = Date()
    let task = makeTask(sources: ["/a"])
    #expect(staleNotices([task], records: [], now: now, alreadySent: [:]).isEmpty)
    let records = [record(task, .failed, now - 3600), record(task, .failed, now - 8 * 86400)]
    #expect(staleNotices([task], records: records, now: now, alreadySent: [:]).count == 1)
}

@Test func healthWarningMeansNotAllBackedUp() {
    let now = Date()
    var task = makeTask(sources: ["/a"])
    task.lastSuccess = now - 60
    let records = [record(task, .success, now - 60)]
    #expect(isAllBackedUp([task], records: records, reports: [report()], now: now))
    #expect(!isAllBackedUp([task], records: records, reports: [report(messages: ["x"])], now: now))
    task.staleAfterDays = 30
    task.lastSuccess = now - 10 * 86400
    #expect(isAllBackedUp([task], records: records, reports: [], now: now))
}

@Test func selectionCoveredByATickedFolderIsFlagged() {
    #expect(coveringFolder("/a/b/c.txt", in: ["/a/b"]) == "/a/b")
    #expect(coveringFolder("/a/bc.txt", in: ["/a/b"]) == nil)
    #expect(coveringFolder("/a/b", in: ["/a/b"]) == nil)
}

@Test func repeatedFailuresReuseOneNotification() {
    let task = makeTask(sources: ["/a"])
    let first = notices(for: .finished(record(task, .failed)), task: task)
    let second = notices(for: .finished(record(task, .failed)), task: task)
    #expect(first[0].id == second[0].id)
}
