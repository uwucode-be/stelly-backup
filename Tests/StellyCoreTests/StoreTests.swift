import Foundation
import Testing
@testable import StellyCore

func makeTask(sources: [String] = [], folder: String = "StellyBackup/t") -> BackupTask {
    BackupTask(name: "Docs", sources: sources,
               destination: .disk(DiskDestination(volumeUUID: "UUID-1", volumeName: "T7", folder: folder)))
}

func makeRecord(status: RunStatus, start: Date) -> RunRecord {
    RunRecord(taskID: UUID(), taskName: "Docs", trigger: "manuel", start: start, status: status)
}

@Test func configRoundTrips() throws {
    let store = ConfigStore(directory: try tempDir())
    var task = makeTask(sources: ["/a"])
    task.lastSuccess = Date(timeIntervalSince1970: 1000)
    try store.save([task])
    #expect(try store.load() == [task])
    #expect(task.excludes == [".Trash", ".DS_Store", "Library/Caches"])
    #expect(task.retention == Retention(daily: 7, weekly: 4, monthly: 12))
}

@Test func missingConfigIsEmpty() throws {
    #expect(try ConfigStore(directory: try tempDir()).load().isEmpty)
}

@Test func corruptConfigThrows() throws {
    let dir = try tempDir()
    try Data("{oops".utf8).write(to: dir.appending(path: "tasks.json"))
    #expect(throws: (any Error).self) { try ConfigStore(directory: dir).load() }
}

@Test func recoverMarksRunningAsInterrupted() throws {
    let journal = Journal(directory: try tempDir())
    try journal.write(makeRecord(status: .running, start: Date()))
    try journal.recover(now: Date())
    #expect(try journal.all().map(\.status) == [.interrupted])
}

@Test func recoverPurgesAfter90Days() throws {
    let journal = Journal(directory: try tempDir())
    let now = Date()
    let day: TimeInterval = 86400
    try journal.write(makeRecord(status: .success, start: now - 89 * day))
    try journal.write(makeRecord(status: .success, start: now - 91 * day))
    try journal.write(makeRecord(status: .failed, start: now))
    try journal.recover(now: now)
    #expect(try journal.all().map(\.status) == [.failed, .success])
}
