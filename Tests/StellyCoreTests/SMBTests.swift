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
    var attempts = 0
    init(_ root: URL) { self.root = root }
    func mountPoint(_ d: SMBDestination, password: String) async throws -> URL {
        attempts += 1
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
    bench.shares.attempts = 0  // creating the repository mounted it once
    bench.f.task.schedule = .everyHours(1)
    let store = ConfigStore(directory: try tempDir())
    try store.save([bench.f.task])
    let coordinator = Coordinator(
        runner: bench.runner(), store: store, journal: bench.f.journal,
        healthStore: HealthStore(directory: try tempDir()), volumes: FakeVolumes(list: []),
        health: { volume, now in await DiskHealth(diskutil: "/nulle/part").check(volume, now: now) })
    let start = Date()
    // One attempt, then spaced out: 5 minutes, then 15.
    for (seconds, expected) in [(0, 1), (60, 1), (301, 2), (600, 2), (1300, 3)] {
        await coordinator.tick(now: start.addingTimeInterval(Double(seconds)))
        await coordinator.idle()
        #expect(bench.shares.attempts == expected, "à \(seconds) s")
    }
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

@Test func refusalsFromTheServerAreNotSilent() {
    for code in [EAUTH, EACCES, EPERM, -5999, -5045, -5046, -5998, -6003] {
        #expect(mountError(Int32(code)) == .badShareCredentials, "\(code)")
    }
    #expect(mountError(ETIMEDOUT) == .unreachable)
    #expect(mountError(EHOSTUNREACH) == .unreachable)
}

@Test func theSameShareWrittenTwoWaysIsAlreadyUsed() {
    var task = makeTask()
    task.destination = .smb(SMBDestination(host: "nas.local", share: "home", user: "a", folder: "x"))
    #expect(isUsed(.smb(SMBDestination(host: "NAS", share: "Home", user: "b", folder: "x/")), by: [task]))
}

@Test func aFolderCannotLeaveTheShare() throws {
    let out = Destination.smb(SMBDestination(host: "nas", share: "home", user: "a", folder: "a/../../x"))
    #expect(throws: RepoError.badFolder) {
        try Repository.resolve(out, volumes: FakeVolumes(list: []), password: "pw", share: try tempDir())
    }
}

@Test func connectionTestAdmitsAnUncheckedPassword() {
    #expect(connectionMessage(for: .notARepository, existing: false, bucket: false, passwordChecked: false)
        == "Connexion réussie. Partage déjà monté : le mot de passe n'a pas été vérifié.")
}

@Test func aShareThatStopsAnsweringIsNotUsed() async {
    #expect(await answers(within: .seconds(2)) { true })
    #expect(!(await answers(within: .seconds(2)) { false }))
    #expect(!(await answers(within: .milliseconds(100)) { Thread.sleep(forTimeInterval: 1); return true }))
}

/// A dead share makes restic end on "wrong password": the timeouts are the real reason.
@Test func timeoutsOnTheShareAreNamedBeforeTheWrongPassword() async throws {
    let bench = try await SMBBench()
    try bench.f.add("a")
    let script = try tempDir().appending(path: "restic")
    try Data("""
    #!/bin/sh
    [ "$1" = backup ] || exit 0
    echo 'List(key) returned error: fdopendir /Volumes/x/keys: operation timed out' >&2
    echo 'Fatal: wrong password or no key found' >&2
    exit 12
    """.utf8).write(to: script)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
    let (record, _) = try await bench.runner(ResticClient(binary: script))
        .run(bench.f.task, trigger: "manuel", now: Date())
    #expect(record.errors.first == "Le serveur ne répond pas.", "\(record.errors)")
}
