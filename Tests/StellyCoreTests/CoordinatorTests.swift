import Foundation
import Testing
@testable import StellyCore

/// Counts health checks and returns the wanted verdict.
private actor FakeHealth {
    var calls = 0
    var bad = false
    func setBad(_ value: Bool) { bad = value }
    func check(_ volume: Volume, _ now: Date) -> HealthReport {
        calls += 1
        return HealthReport(
            volumeUUID: volume.uuid, date: now, fileSystem: bad ? .bad : .ok, write: .ok,
            smart: .unavailable, freeRatio: 0.5, writeMBps: 100, messages: bad ? ["abîmé"] : [])
    }
}

private struct Bench {
    var f: Fixture
    let store: ConfigStore
    let health = FakeHealth()
    let coordinator: Coordinator
    let disk: URL

    init(runOnConnect: Bool = true, schedule: Schedule? = nil) async throws {
        disk = try tempDir().appending(path: "disk")
        try FileManager.default.createDirectory(at: disk, withIntermediateDirectories: true)
        f = try await Fixture(volume: Volume(uuid: "FAKE", name: "Fake", url: disk))
        try f.add("a")
        f.task.runOnConnect = runOnConnect
        f.task.schedule = schedule
        store = ConfigStore(directory: try tempDir())
        try store.save([f.task])
        let health = health
        coordinator = Coordinator(
            runner: f.runner, store: store, journal: f.journal, healthStore: HealthStore(directory: try tempDir()),
            volumes: f.volumes, health: { await health.check($0, $1) })
    }

    var task: BackupTask { get throws { try store.load()[0] } }
    func unplug() throws { try FileManager.default.moveItem(at: disk, to: disk.appendingPathExtension("off")) }
    func plug() throws { try FileManager.default.moveItem(at: disk.appendingPathExtension("off"), to: disk) }
}

@Test func connectChecksHealthThenRunsFlaggedTasks() async throws {
    let bench = try await Bench()
    await bench.coordinator.volumesChanged(now: Date())
    await bench.coordinator.idle()
    #expect(await bench.health.calls == 1)
    #expect(try bench.f.journal.all().map(\.status) == [.success])
    #expect(try bench.f.journal.all()[0].trigger == "branchement")
    #expect(try bench.f.journal.all()[0].health != nil)
    #expect(try bench.task.lastSuccess != nil)
    #expect(try bench.task.lastCheck != nil)
}

@Test func unflaggedTaskOnlyGetsTheHealthCheck() async throws {
    let bench = try await Bench(runOnConnect: false)
    await bench.coordinator.volumesChanged(now: Date())
    await bench.coordinator.idle()
    #expect(await bench.health.calls == 1)
    #expect(try bench.f.journal.all().isEmpty)
}

@Test func unhealthyDiskIsNeverWritten() async throws {
    let bench = try await Bench()
    await bench.health.setBad(true)
    await bench.coordinator.volumesChanged(now: Date())
    await bench.coordinator.idle()
    await #expect(throws: CoordinatorError.unhealthyDisk) {
        try await bench.coordinator.backupNow(bench.f.task.id, now: Date())
    }
    #expect(try await bench.f.snapshotCount() == 0)
}

@Test func noRerunWithinOneHourAndReconnectChecksAgain() async throws {
    let bench = try await Bench()
    let now = Date()
    await bench.coordinator.volumesChanged(now: now)
    await bench.coordinator.idle()
    try bench.unplug()
    await bench.coordinator.volumesChanged(now: now + 60)
    try bench.plug()
    await bench.coordinator.volumesChanged(now: now + 120)
    await bench.coordinator.idle()
    #expect(await bench.health.calls == 2)
    #expect(try bench.f.journal.all().count == 1)
}

@Test func rapidChangesNeverOverlap() async throws {
    let bench = try await Bench()
    await withTaskGroup(of: Void.self) { group in
        for _ in 0..<20 { group.addTask { await bench.coordinator.volumesChanged(now: Date()) } }
    }
    await bench.coordinator.idle()
    #expect(await bench.health.calls == 1)
    #expect(try bench.f.journal.all().map(\.status) == [.success])
}

@Test func absentDiskLeavesNoTrace() async throws {
    let bench = try await Bench(schedule: .everyHours(1))
    try bench.unplug()
    await bench.coordinator.volumesChanged(now: Date())
    await bench.coordinator.tick(now: Date())
    await bench.coordinator.idle()
    #expect(await bench.health.calls == 0)
    #expect(try bench.f.journal.all().isEmpty)
}

@Test func dueTaskRunsOnTickOnce() async throws {
    let bench = try await Bench(runOnConnect: false, schedule: .everyHours(1))
    let now = Date()
    await bench.coordinator.tick(now: now)
    await bench.coordinator.tick(now: now)
    await bench.coordinator.idle()
    #expect(try bench.f.journal.all().map(\.trigger) == ["planning"])
}

@Test func editsMadeDuringARunSurvive() async throws {
    let bench = try await Bench()
    await bench.coordinator.volumesChanged(now: Date())
    try bench.store.update { $0[0].name = "Renommée" }
    await bench.coordinator.idle()
    #expect(try bench.task.name == "Renommée")
    #expect(try bench.task.lastSuccess != nil)
}

@Test(.timeLimit(.minutes(1))) func stopAllRefusesFurtherWork() async throws {
    let bench = try await Bench()
    await bench.coordinator.stopAll()
    await bench.coordinator.volumesChanged(now: Date())
    await bench.coordinator.idle()
    #expect(try bench.f.journal.all().isEmpty)
}

/// A health check during which the disk is pulled out, once.
private actor YankingHealth {
    var calls = 0
    let pull: @Sendable () -> Void
    init(pull: @escaping @Sendable () -> Void) { self.pull = pull }
    func check(_ volume: Volume, _ now: Date) -> HealthReport {
        calls += 1
        if calls == 1 { pull() }
        return HealthReport(
            volumeUUID: volume.uuid, date: now, fileSystem: calls == 1 ? .bad : .ok, write: .ok,
            smart: .unavailable, freeRatio: 0.5, writeMBps: 1, messages: [])
    }
}

@Test func verdictFromAPulledDiskIsDiscarded() async throws {
    let bench = try await Bench()
    let disk = bench.disk
    let health = YankingHealth(pull: {
        try? FileManager.default.moveItem(at: disk, to: disk.appendingPathExtension("off"))
    })
    let healthStore = HealthStore(directory: try tempDir())
    let coordinator = Coordinator(
        runner: bench.f.runner, store: bench.store, journal: bench.f.journal, healthStore: healthStore,
        volumes: bench.f.volumes, health: { await health.check($0, $1) })
    await coordinator.volumesChanged(now: Date())
    await coordinator.idle()
    #expect(healthStore.latest("FAKE") == nil)
    try bench.plug()
    await coordinator.volumesChanged(now: Date())
    await coordinator.idle()
    #expect(await health.calls == 2)
    #expect(try bench.f.journal.all().map(\.status) == [.success])
}
