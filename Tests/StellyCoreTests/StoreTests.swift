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

@Test func appDataIsOwnerOnly() throws {
    let dir = try tempDir().appending(path: "home")
    let store = ConfigStore(directory: dir)
    try store.save([makeTask()])
    func mode(_ url: URL) throws -> Int {
        (try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int) ?? -1
    }
    #expect(try mode(dir) == 0o700)
    #expect(try mode(dir.appending(path: "tasks.json")) == 0o600)
}

@Test func diskAndS3FoldersCannotClimb() {
    let disk = Destination.disk(DiskDestination(volumeUUID: "U", volumeName: "T7", folder: "a/../x"))
    let s3 = Destination.s3(S3Destination(
        endpoint: "https://s3.example.com", bucket: "b", prefix: "../p", region: nil, readData: false))
    for destination in [disk, s3] {
        #expect(throws: RepoError.badFolder) {
            try Repository.resolve(destination, volumes: FakeVolumes(list: []), password: "pw",
                                   s3: S3Keys(accessKey: "a", secretKey: "s"))
        }
    }
}

@Test func removeKeepsRunning() throws {
    let journal = Journal(directory: try tempDir())
    let done = makeRecord(status: .failed, start: Date())
    let live = makeRecord(status: .running, start: Date())
    try journal.write(done); try journal.write(live)
    #expect(try journal.remove(ids: [done.id, live.id]) == 1)
    #expect(try journal.all().map(\.id) == [live.id])
}
