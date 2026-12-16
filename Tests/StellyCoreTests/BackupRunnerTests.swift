import Foundation
import Testing
@testable import StellyCore

/// A task with its repository, on a fake disk (a temp folder) or on a real disk image.
struct Fixture {
    let source: URL
    let runner: BackupRunner
    let journal: Journal
    let secrets = MemoryStore()
    var task: BackupTask
    let volumes: any VolumeLocating

    init(volume: Volume? = nil) async throws {
        let volume = try volume ?? Volume(uuid: "FAKE", name: "Fake", url: tempDir())
        volumes = volume.uuid == "FAKE" ? FakeVolumes(list: [volume]) : SystemVolumes()
        source = try tempDir()
        journal = Journal(directory: try tempDir())
        task = BackupTask(
            name: "Docs", sources: [source.path],
            destination: DiskDestination(volumeUUID: volume.uuid, volumeName: volume.name, folder: "repo"),
            recoveryExported: true)
        secrets.set("pw-tres-secret", for: task.id)
        runner = BackupRunner(client: testClient(), secrets: secrets, volumes: volumes, journal: journal)
        try await Repository.create(repo(), client: testClient())
    }

    func repo() throws -> ResticRepo {
        try Repository.resolve(task.destination, volumes: volumes, password: "pw-tres-secret")
    }

    func add(_ name: String, _ content: String = "x") throws {
        try Data(content.utf8).write(to: source.appending(path: name))
    }

    func addRandom(_ name: String, megabytes: Int) throws {
        var data = Data(count: megabytes * 1_000_000)
        data.withUnsafeMutableBytes { arc4random_buf($0.baseAddress!, $0.count) }
        try data.write(to: source.appending(path: name))
    }

    func run(now: Date = Date()) async throws -> (RunRecord, BackupTask) {
        try await runner.run(task, trigger: "manuel", now: now)
    }

    func snapshotCount() async throws -> Int {
        let r = try await testClient().run(["snapshots", "--json"], repo: repo())
        let list = try JSONSerialization.jsonObject(with: r.lines.first ?? Data()) as? [Any]
        return list?.count ?? -1
    }
}

func volume(of disk: DiskImage) -> Volume {
    Volume(uuid: disk.uuid, name: disk.mount.lastPathComponent, url: disk.mount)
}

@Test func successfulBackupRecordsCountsAndLastSuccess() async throws {
    let f = try await Fixture()
    try f.add("a"); try f.add("b", "y")
    let (record, task) = try await f.run()
    #expect(record.status == .success)
    #expect(record.filesNew == 2)
    #expect(record.bytesAdded > 0)
    #expect(task.lastSuccess != nil)
    #expect(task.lastPrune != nil)
    #expect(try f.journal.all().map(\.status) == [.success])
}

@Test func unreadableFileGivesPartial() async throws {
    let f = try await Fixture()
    try f.add("ok"); try f.add("locked")
    let locked = f.source.appending(path: "locked").path
    try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked)
    let (record, task) = try await f.run()
    #expect(record.status == .partial)
    #expect(record.errors.contains { $0.contains("locked") })
    #expect(task.lastSuccess == nil)
}

@Test func missingSourceGivesPartialAndIsListed() async throws {
    var f = try await Fixture()
    try f.add("a")
    f.task.sources.append("/nulle/part")
    let (record, _) = try await f.run()
    #expect(record.status == .partial)
    #expect(record.errors.contains { $0.contains("/nulle/part") })
    // Today's latest, plus the oldest one, which restic keeps while the window is not full.
    #expect(try await f.snapshotCount() == 2)
}

@Test func allSourcesMissingFails() async throws {
    var f = try await Fixture()
    f.task.sources = ["/nulle/part"]
    let (record, _) = try await f.run()
    #expect(record.status == .failed)
    #expect(try await f.snapshotCount() == 0)
}

@Test func refusesWithoutRecoveryExport() async throws {
    var f = try await Fixture()
    f.task.recoveryExported = false
    await #expect(throws: RunError.recoveryNotExported) { try await f.run() }
}

@Test func refusesWhenSourceContainsRepository() async throws {
    var f = try await Fixture()
    let repoParent = try URL(filePath: f.repo().path).deletingLastPathComponent().path
    f.task.sources = [repoParent]
    await #expect(throws: RunError.sourceContainsRepository) { try await f.run() }
    f.task.sources = ["/"]
    await #expect(throws: RunError.sourceContainsRepository) { try await f.run() }
}

@Test func secondConcurrentRunThrowsAlreadyRunning() async throws {
    let f = try await Fixture()
    try f.addRandom("big", megabytes: 20)
    async let first = Result { try await f.run() }
    async let second = Result { try await f.run() }
    let results = await [first, second]
    let refused = results.filter {
        if case .failure(let error) = $0 { return error as? RunError == .alreadyRunning }
        return false
    }
    #expect(refused.count == 1)
}

extension Result where Failure == any Error {
    init(_ body: () async throws -> Success) async {
        do { self = .success(try await body()) } catch { self = .failure(error) }
    }
}

@Test func diskFullFails() async throws {
    let disk = try DiskImage(sizeMB: 60)
    let f = try await Fixture(volume: volume(of: disk))
    try f.addRandom("big", megabytes: 120)
    let (record, task) = try await f.run()
    #expect(record.status == .failed)
    #expect(!record.errors.isEmpty)
    #expect(task.lastSuccess == nil)
}

@Test func detachDuringRunIsInterruptedAndNextRunSucceeds() async throws {
    let disk = try DiskImage(sizeMB: 900)
    let f = try await Fixture(volume: volume(of: disk))
    try f.addRandom("big", megabytes: 400)
    let data = try URL(filePath: f.repo().path).appending(path: "data")
    async let running = f.run()
    // Pull the disk as soon as the first pack reaches it.
    while (FileManager.default.enumerator(at: data, includingPropertiesForKeys: [.isRegularFileKey])?
        .contains { (try? ($0 as? URL)?.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true }) != true {
        try await Task.sleep(for: .milliseconds(20))
    }
    try disk.detach()
    let (record, task) = try await running
    #expect(record.status == .interrupted)
    #expect(task.lastSuccess == nil)

    try disk.attach()
    try FileManager.default.removeItem(at: f.source.appending(path: "big"))
    try f.add("small")
    // Same volume UUID, possibly a new mount point.
    let (next, _) = try await f.run()
    #expect(next.status == .success, "\(next.errors)")
}

@Test func passwordNeverInJournal() async throws {
    var f = try await Fixture()
    try f.add("pw-tres-secret")
    try FileManager.default.setAttributes(
        [.posixPermissions: 0], ofItemAtPath: f.source.appending(path: "pw-tres-secret").path)
    f.task.sources.append("/pw-tres-secret")
    _ = try await f.run()
    let written = try f.journal.all()
    #expect(!written[0].errors.joined().contains("pw-tres-secret"))
}

@Test func retentionKeepsOnePerDayPlusTheOldest() async throws {
    var f = try await Fixture()
    for i in 0..<3 {
        try f.add("f\(i)")
        f.task = try await f.run().1
    }
    // Today's latest, plus the oldest one, which restic keeps while the window is not full.
    #expect(try await f.snapshotCount() == 2)
}
