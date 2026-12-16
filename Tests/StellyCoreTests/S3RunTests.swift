import Foundation
import Testing
@testable import StellyCore

private let hasMinio = FileManager.default.fileExists(atPath: minioPath)

/// An S3 task against a local server.
private struct S3Bench {
    var f: Fixture
    let server: LocalS3
    let s3Secrets = MemoryStore()
    var runner: BackupRunner

    init() async throws {
        f = try await Fixture()
        server = try await LocalS3()
        f.task.destination = server.destination(prefix: f.task.id.uuidString)
        try s3Secrets.setS3Keys(server.keys, for: f.task.id)
        runner = BackupRunner(client: testClient(), secrets: f.secrets, volumes: f.volumes,
                              journal: f.journal, s3Secrets: s3Secrets)
        try await Repository.create(repo(), client: testClient())
    }

    func repo() throws -> ResticRepo {
        try Repository.resolve(f.task.destination, volumes: f.volumes,
                               password: "pw-tres-secret", s3: server.keys)
    }

    func run(now: Date = Date(), trigger: String = "planning") async throws -> (RunRecord, BackupTask) {
        try await runner.run(f.task, trigger: trigger, now: now)
    }
}

@Test(.enabled(if: hasMinio, "MinIO absent")) func s3BackupSucceeds() async throws {
    let bench = try await S3Bench()
    try bench.f.add("a")
    let (record, task) = try await bench.run()
    #expect(record.status == .success, "\(record.errors)")
    #expect(task.lastSuccess != nil && task.lastCheck != nil && task.lastPrune != nil)
}

@Test(.enabled(if: hasMinio, "MinIO absent")) func s3CheckAndPruneAreMonthly() async throws {
    var bench = try await S3Bench()
    try bench.f.add("a")
    let now = Date()
    bench.f.task = try await bench.run(now: now).1
    bench.f.task = try await bench.run(now: now + 10 * 86400).1
    #expect(bench.f.task.lastCheck == now && bench.f.task.lastPrune == now)
    bench.f.task = try await bench.run(now: now + 31 * 86400).1
    #expect(bench.f.task.lastCheck == now + 31 * 86400)
    #expect(bench.f.task.lastPrune == now + 31 * 86400)
}

@Test func s3CheckReadsNoDataUnlessAsked() {
    var destination = S3Destination(endpoint: "https://x", bucket: "b", prefix: "p", region: nil, readData: false)
    #expect(checkArguments(.s3(destination), part: 2) == ["check"])
    destination.readData = true
    #expect(checkArguments(.s3(destination), part: 2) == ["check", "--read-data-subset=3/12"])
}

@Test(.enabled(if: hasMinio, "MinIO absent"), .timeLimit(.minutes(2)))
func unreachableS3FailsQuicklyAndIsJournalled() async throws {
    let bench = try await S3Bench()
    try bench.f.add("a")
    bench.server.stop()
    await bench.runner.setRemoteTimeout(.seconds(3))
    let (record, task) = try await bench.run()
    #expect(record.status == .failed)
    #expect(record.errors.first == "Le serveur ne répond pas.", "\(record.errors)")
    #expect(task.lastSuccess == nil)
    #expect(try bench.f.journal.all().count == 1)
}

@Test(.enabled(if: hasMinio, "MinIO absent"), .timeLimit(.minutes(3)))
func serverLostMidUploadIsNotSuccessAndTheNextRunSucceeds() async throws {
    var bench = try await S3Bench()
    try bench.f.addRandom("big", megabytes: 200)
    let running = Task { [bench] in try await bench.run() }
    try await Task.sleep(for: .milliseconds(900))
    bench.server.stop()
    try await Task.sleep(for: .seconds(2))
    running.cancel()
    let (record, task) = try await running.value
    // The upload may have finished before the server went away.
    if record.status != .success { #expect(task.lastSuccess == nil) }
    try await bench.server.start()
    try FileManager.default.removeItem(at: bench.f.source.appending(path: "big"))
    try bench.f.add("small")
    bench.f.task = task
    let (next, _) = try await bench.run()
    #expect(next.status == .success, "\(next.errors)")
}

@Test(.enabled(if: hasMinio, "MinIO absent")) func theSecretKeyNeverReachesTheJournal() async throws {
    let bench = try await S3Bench()
    try bench.f.add(bench.server.keys.secretKey)
    try FileManager.default.setAttributes(
        [.posixPermissions: 0], ofItemAtPath: bench.f.source.appending(path: bench.server.keys.secretKey).path)
    let (record, _) = try await bench.run()
    #expect(!record.errors.joined().contains(bench.server.keys.secretKey), "\(record.errors)")
}

@Test func recoverySheetGivesTheS3CommandWithoutTheSecretKey() {
    var task = makeTask()
    task.destination = .s3(S3Destination(
        endpoint: "https://s3.example.com", bucket: "b", prefix: "p", region: "eu-west-3", readData: false))
    let sheet = recoverySheet(task: task, password: "s3cret", accessKey: "AKID")
    #expect(sheet.contains("restic -r \"s3:https://s3.example.com/b/p\" restore latest --target"))
    #expect(sheet.contains("export AWS_ACCESS_KEY_ID=\"AKID\""))
    #expect(sheet.contains("export AWS_SECRET_ACCESS_KEY="))
    #expect(sheet.contains("eu-west-3"))
    #expect(sheet.contains("s3cret"))
}

@Test(.enabled(if: hasMinio, "MinIO absent")) func s3TaskRunsOnScheduleWithoutHealthCheck() async throws {
    var bench = try await S3Bench()
    try bench.f.add("a")
    bench.f.task.schedule = .everyHours(1)
    let store = ConfigStore(directory: try tempDir())
    try store.save([bench.f.task])
    let coordinator = Coordinator(
        runner: bench.runner, store: store, journal: bench.f.journal,
        healthStore: HealthStore(directory: try tempDir()), volumes: FakeVolumes(list: []),
        health: { volume, now in await DiskHealth(diskutil: "/nulle/part").check(volume, now: now) })
    await coordinator.tick(now: Date())
    await coordinator.idle()
    #expect(try bench.f.journal.all().map(\.status) == [.success])
    #expect(try bench.f.journal.all()[0].health == nil)
    #expect(try store.load()[0].lastSuccess != nil)
}
