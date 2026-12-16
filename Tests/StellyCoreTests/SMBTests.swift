import Foundation
import Testing
@testable import StellyCore

private let nas = SMBDestination(host: "Syn-HappyHouse.local", share: "Sauvegardes été", user: "alexis", folder: "repo")

@Test func matchesHostAndShareIgnoringUserAndCase() {
    #expect(matches(mountedFrom: "//autre@syn-happyhouse._smb._tcp.local/sauvegardes%20%C3%A9t%C3%A9",
                    type: "smbfs", destination: nas))
    #expect(!matches(mountedFrom: "//alexis@autre.local/Sauvegardes%20été", type: "smbfs", destination: nas))
}

@Test func encodedSpacesAndAccentsMatch() {
    // macOS may report the accent decomposed.
    #expect(matches(mountedFrom: "//alexis@SYN-HAPPYHOUSE.local/Sauvegardes%20e%CC%81te%CC%81",
                    type: "smbfs", destination: nas))
}

@Test func leftoverFolderIsRejected() {
    #expect(!matches(mountedFrom: "//alexis@Syn-HappyHouse.local/Sauvegardes%20été", type: "apfs", destination: nas))
    #expect(!matches(mountedFrom: "/dev/disk3s1", type: "apfs", destination: nas))
}

@Test func otherShareAtSameNameIsRejected() {
    #expect(!matches(mountedFrom: "//alexis@Syn-HappyHouse.local/homes", type: "smbfs", destination: nas))
}

/// A share that is a temp folder, or one that cannot be mounted.
private final class FakeShares: ShareMounting, @unchecked Sendable {
    let root: URL
    var error: RepoError?
    init(_ root: URL) { self.root = root }
    func mountPoint(_ d: SMBDestination, password: String) async throws -> URL {
        if let error { throw error }
        return root
    }
    func holds(_ url: URL, _ d: SMBDestination) -> Bool { FileManager.default.fileExists(atPath: url.path) }
}

private struct SMBBench {
    var f: Fixture
    let shares: FakeShares
    let passwords = MemoryStore()

    init() async throws {
        f = try await Fixture()
        let root = try tempDir().appending(path: "share")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        shares = FakeShares(root)
        f.task.destination = .smb(nas)
        passwords.set("mot@de:passe/smb", for: f.task.id)
        try await Repository.create(open(), client: testClient())
    }

    func open() async throws -> ResticRepo {
        try await Repository.open(f.task.destination, volumes: f.volumes, shares: shares,
                                  password: "pw-tres-secret", smbPassword: "mot@de:passe/smb")
    }

    func runner(_ client: ResticClient = testClient()) -> BackupRunner {
        BackupRunner(client: client, secrets: f.secrets, volumes: f.volumes, journal: f.journal,
                     smbSecrets: passwords, shares: shares)
    }
}

@Test func backupToAShare() async throws {
    let bench = try await SMBBench()
    try bench.f.add("a")
    let (record, _) = try await bench.runner().run(bench.f.task, trigger: "planning", now: Date())
    #expect(record.status == .success, "\(record.errors)")
    #expect(FileManager.default.fileExists(atPath: bench.shares.root.path + "/repo/config"))
}

@Test func unreachableShareWaitsWithoutJournal() async throws {
    var bench = try await SMBBench()
    try bench.f.add("a")
    bench.shares.error = .unreachable
    bench.f.task.schedule = .everyHours(1)
    let store = ConfigStore(directory: try tempDir())
    try store.save([bench.f.task])
    let coordinator = Coordinator(
        runner: bench.runner(), store: store, journal: bench.f.journal,
        healthStore: HealthStore(directory: try tempDir()), volumes: FakeVolumes(list: []),
        health: { volume, now in await DiskHealth(diskutil: "/nulle/part").check(volume, now: now) })
    await coordinator.tick(now: Date())
    await coordinator.idle()
    #expect(try bench.f.journal.all().isEmpty)
}

@Test func refusedSharePasswordIsJournalled() async throws {
    let bench = try await SMBBench()
    bench.shares.error = .badShareCredentials
    await #expect(throws: RepoError.badShareCredentials) {
        try await bench.runner().run(bench.f.task, trigger: "planning", now: Date())
    }
    #expect(try bench.f.journal.all().first?.errors == ["Identifiants du partage refusés."])
}

@Test func sourceContainingTheShareIsRefused() async throws {
    var bench = try await SMBBench()
    bench.f.task.sources = [bench.shares.root.path]
    await #expect(throws: RunError.sourceContainsRepository) {
        try await bench.runner().run(bench.f.task, trigger: "manuel", now: Date())
    }
}

@Test(.timeLimit(.minutes(1))) func vanishedMountInterrupts() async throws {
    let bench = try await SMBBench()
    try bench.f.add("a")
    let script = try tempDir().appending(path: "restic")
    try Data("#!/bin/sh\n[ \"$1\" = backup ] && exec sleep 60\nexit 0\n".utf8).write(to: script)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
    var client = ResticClient(binary: script)
    client.killAfter = .seconds(1)
    let runner = bench.runner(client)
    await runner.setPollInterval(.milliseconds(100))
    async let running = runner.run(bench.f.task, trigger: "manuel", now: Date())
    try await Task.sleep(for: .milliseconds(500))
    try FileManager.default.removeItem(at: bench.shares.root)
    #expect(try await running.0.status == .interrupted)
}

@Test func recoverySheetSaysHowToReachTheShare() {
    var task = makeTask()
    task.destination = .smb(nas)
    let sheet = recoverySheet(task: task, password: "s3cret")
    #expect(sheet.contains("smb://Syn-HappyHouse.local/Sauvegardes%20%C3%A9t%C3%A9"))
    #expect(sheet.contains("restic -r \"/Volumes/Sauvegardes été/repo\" restore latest"))
    #expect(sheet.contains("s3cret"))
}
