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
            destination: .disk(DiskDestination(volumeUUID: volume.uuid, volumeName: volume.name, folder: "repo")),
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
    #expect(try await f.snapshotCount() == 1)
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
    #expect(record.errors.first?.hasPrefix("Disque plein") == true, "\(record.errors)")
    #expect(task.lastSuccess == nil)
}

@Test(.timeLimit(.minutes(2))) func detachDuringRunIsInterruptedAndNextRunSucceeds() async throws {
    let disk = try DiskImage(sizeMB: 900)
    let f = try await Fixture(volume: volume(of: disk))
    try f.addRandom("big", megabytes: 400)
    let data = try URL(filePath: f.repo().path).appending(path: "data")
    async let running = f.run()
    // Pull the disk as soon as the first pack reaches it.
    while (FileManager.default.enumerator(at: data, includingPropertiesForKeys: [.isRegularFileKey])?
        .contains { (try? ($0 as? URL)?.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true }) != true {
        try Task.checkCancellation()
        try await Task.sleep(for: .milliseconds(20))
    }
    try disk.detach()
    let (record, task) = try await running
    // Pulling a disk takes a moment: restic may have finished first, which is a real success.
    if record.status != .success {
        #expect(record.status == .interrupted)
        #expect(task.lastSuccess == nil)
    }
    #expect(!record.errors.contains("Données corrompues dans la sauvegarde."))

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

/// A stand-in for restic whose given command never finishes and ignores SIGINT.
private func stuckRestic(on command: String) throws -> ResticClient {
    let script = try tempDir().appending(path: "restic")
    try Data("""
    #!/bin/sh
    case "$1" in
    \(command)) trap '' INT; touch "$0.stuck"; exec sleep 60 ;;
    backup) echo '{"message_type":"summary","files_new":1,"files_changed":0,"data_added":1}' ;;
    esac
    """.utf8).write(to: script)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
    var client = ResticClient(binary: script)
    client.killAfter = .seconds(1)
    return client
}

@Test func partialRunNeverDeletesEarlierVersions() async throws {
    var f = try await Fixture()
    f.task.retention = Retention(daily: 1, weekly: 0, monthly: 0)
    try f.add("doc", "1")
    f.task = try await f.run().1
    try f.add("doc", "22")
    f.task = try await f.run().1
    #expect(try await f.snapshotCount() == 1)
    try f.add("locked")
    try FileManager.default.setAttributes(
        [.posixPermissions: 0], ofItemAtPath: f.source.appending(path: "locked").path)
    let (record, _) = try await f.run()
    #expect(record.status == .partial)
    // The last good version is still there next to the partial one.
    #expect(try await f.snapshotCount() == 2)
}

@Test(.timeLimit(.minutes(1))) func vanishedDiskStopsAStuckRestic() async throws {
    let disk = try tempDir().appending(path: "disk")
    try FileManager.default.createDirectory(at: disk, withIntermediateDirectories: true)
    let f = try await Fixture(volume: Volume(uuid: "FAKE", name: "Fake", url: disk))
    try f.add("a")
    var runner = BackupRunner(
        client: try stuckRestic(on: "backup"), secrets: f.secrets, volumes: f.volumes, journal: f.journal)
    await runner.setPollInterval(.milliseconds(100))
    async let running = runner.run(f.task, trigger: "manuel", now: Date())
    try await Task.sleep(for: .milliseconds(500))
    try FileManager.default.removeItem(at: disk)
    #expect(try await running.0.status == .interrupted)
}

@Test(.timeLimit(.minutes(1))) func cancelDuringCleanupKeepsTheBackupResult() async throws {
    let f = try await Fixture()
    try f.add("a")
    let client = try stuckRestic(on: "forget")
    let runner = BackupRunner(client: client, secrets: f.secrets, volumes: f.volumes, journal: f.journal)
    let running = Task { try await runner.run(f.task, trigger: "manuel", now: Date()) }
    // Cancel only once the cleanup is really running, however loaded the machine is.
    while !FileManager.default.fileExists(atPath: client.binary.path + ".stuck") {
        try await Task.sleep(for: .milliseconds(50))
    }
    running.cancel()
    let (record, task) = try await running.value
    #expect(record.status == .success)
    #expect(task.lastSuccess != nil)
    #expect(task.lastPrune == nil)
}

@Test func refusesASourceHoldingAnotherTasksRepository() async throws {
    var f = try await Fixture()
    let other = try URL(filePath: f.repo().path).deletingLastPathComponent()
        .appending(path: "StellyBackup/autre")
    try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
    f.task.sources = [other.path]
    await #expect(throws: RunError.sourceContainsRepository) { try await f.run() }
}

@Test func firstSuccessChecksPartOneThenWaitsAWeek() async throws {
    var f = try await Fixture()
    try f.add("a")
    let now = Date()
    f.task = try await f.run(now: now).1
    #expect(f.task.checkPart == 1)
    #expect(f.task.lastCheck != nil)
    f.task = try await f.run(now: now + 86400).1
    #expect(f.task.checkPart == 1)
    f.task = try await f.run(now: now + 8 * 86400).1
    #expect(f.task.checkPart == 2)
}

@Test func partRotatesAfterTwelve() async throws {
    var f = try await Fixture()
    try f.add("a")
    f.task.checkPart = 11
    #expect(try await f.run().1.checkPart == 0)
}

@Test func corruptPackFailsAndSkipsForget() async throws {
    var f = try await Fixture()
    f.task.retention = Retention(daily: 1, weekly: 0, monthly: 0)
    try f.addRandom("a", megabytes: 1)
    f.task = try await f.run().1
    let lastSuccess = f.task.lastSuccess
    let data = try URL(filePath: f.repo().path).appending(path: "data")
    for name in FileManager.default.subpaths(atPath: data.path)! where name.utf8.count > 64 {
        let pack = data.appending(path: name)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: pack.path)
        var bytes = try Data(contentsOf: pack)
        bytes[bytes.count / 2] ^= 0xFF
        try bytes.write(to: pack)
    }
    // Each check reads one twelfth of the packs: walk the twelfths until a damaged one is read.
    var record: RunRecord?
    var count = 0
    for part in 0..<12 where record?.status != .failed {
        f.task.checkPart = part
        f.task.lastCheck = nil
        count = try await f.snapshotCount()
        let result = try await f.run()
        record = result.0
        if record?.status == .failed {
            #expect(result.1.lastSuccess == f.task.lastSuccess)
        } else {
            f.task = result.1
        }
    }
    #expect(record?.status == .failed)
    #expect(record?.errors.first == "Données corrompues dans la sauvegarde.")
    #expect(try await f.snapshotCount() == count + 1)
    #expect(lastSuccess != nil)
}

@Test func scheduledRefusalIsJournalled() async throws {
    let f = try await Fixture()
    f.secrets.delete(f.task.id)
    await #expect(throws: RunError.noPassword) {
        try await f.runner.run(f.task, trigger: "planning", now: Date())
    }
    #expect(try f.journal.all().map(\.status) == [.failed])
}

@Test func manualRefusalIsNot() async throws {
    let f = try await Fixture()
    f.secrets.delete(f.task.id)
    await #expect(throws: RunError.noPassword) { try await f.run() }
    #expect(try f.journal.all().isEmpty)
}

@Test func healthSummaryIsRecorded() async throws {
    let f = try await Fixture()
    try f.add("a")
    let (record, _) = try await f.runner.run(f.task, trigger: "planning", now: Date(), health: "Disque sain")
    #expect(record.health == "Disque sain")
}

@Test func diskLostDuringTheCheckIsNotReportedAsCorruption() async throws {
    let disk = try tempDir().appending(path: "disk")
    try FileManager.default.createDirectory(at: disk, withIntermediateDirectories: true)
    let f = try await Fixture(volume: Volume(uuid: "FAKE", name: "Fake", url: disk))
    try f.add("a")
    let script = try tempDir().appending(path: "restic")
    try Data("""
    #!/bin/sh
    case "$1" in
    backup) echo '{"message_type":"summary","files_new":1,"files_changed":0,"data_added":1}' ;;
    check) rm -rf "\(disk.path)"; exit 1 ;;
    esac
    """.utf8).write(to: script)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
    let runner = BackupRunner(
        client: ResticClient(binary: script), secrets: f.secrets, volumes: f.volumes, journal: f.journal)
    let (record, task) = try await runner.run(f.task, trigger: "manuel", now: Date())
    #expect(record.status == .success)
    #expect(!record.errors.contains("Données corrompues dans la sauvegarde."))
    #expect(task.lastCheck == nil)
    // Nothing is deleted after a check that did not finish.
    #expect(task.lastPrune == nil)
}

@Test func unreadableCheckIsNotCalledCorruption() async throws {
    let f = try await Fixture()
    try f.add("a")
    let script = try tempDir().appending(path: "restic")
    try Data("""
    #!/bin/sh
    case "$1" in
    backup) echo '{"message_type":"summary","files_new":1,"files_changed":0,"data_added":1}' ;;
    check) echo 'Fatal: read error' >&2; exit 1 ;;
    esac
    """.utf8).write(to: script)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
    let runner = BackupRunner(
        client: ResticClient(binary: script), secrets: f.secrets, volumes: f.volumes, journal: f.journal)
    let (record, task) = try await runner.run(f.task, trigger: "planning", now: Date())
    #expect(record.status == .partial)
    #expect(record.errors.first == "Relecture de la sauvegarde impossible.")
    #expect(task.lastPrune == nil && task.lastSuccess == nil)
}

@Test func automaticRunNeverWaitsForAPasswordWindow() async throws {
    let f = try await Fixture()
    try f.add("a")
    f.secrets.lock(f.task.id)
    await #expect(throws: RunError.keychainLocked) {
        try await f.runner.run(f.task, trigger: "planning", now: Date())
    }
    #expect(try f.journal.all().map(\.status) == [.failed])
    // A manual run may ask: the person is there.
    #expect(try await f.run().0.status == .success)
}

/// An S3 server that answers once, then goes silent while the backup is running.
@Test(.timeLimit(.minutes(1))) func silentServerStopsARemoteBackup() async throws {
    var f = try await Fixture()
    try f.add("a")
    f.task.destination = .s3(S3Destination(
        endpoint: "http://127.0.0.1:9", bucket: "b", prefix: "p", region: nil, readData: false))
    let keys = MemoryStore()
    try keys.setS3Keys(S3Keys(accessKey: "a", secretKey: "b"), for: f.task.id)
    let dir = try tempDir()
    let script = dir.appending(path: "restic")
    try Data("""
    #!/bin/sh
    case "$1" in
    cat) if [ -f "\(dir.path)/seen" ]; then exec sleep 60; fi; touch "\(dir.path)/seen" ;;
    backup) exec sleep 60 ;;
    esac
    """.utf8).write(to: script)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
    var client = ResticClient(binary: script)
    client.killAfter = .seconds(1)
    let runner = BackupRunner(
        client: client, secrets: f.secrets, volumes: f.volumes, journal: f.journal, s3Secrets: keys)
    await runner.setRemoteProbe(every: .milliseconds(200), timeout: .seconds(1))
    let (record, task) = try await runner.run(f.task, trigger: "planning", now: Date())
    #expect(record.status == .failed)
    #expect(record.errors.first == "Le serveur ne répond pas.", "\(record.errors)")
    #expect(task.lastSuccess == nil)
}
