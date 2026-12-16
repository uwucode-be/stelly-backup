import Foundation
import Testing
@testable import StellyCore

private let hasMinio = FileManager.default.fileExists(atPath: minioPath)

private func repo(_ destination: Destination, _ keys: S3Keys) throws -> ResticRepo {
    try Repository.resolve(destination, volumes: FakeVolumes(list: []), password: "pw", s3: keys)
}

@Test(.enabled(if: hasMinio, "MinIO absent")) func createBackupRestoreRoundTrip() async throws {
    let server = try await LocalS3()
    let repo = try repo(server.destination(), server.keys)
    try await Repository.create(repo, client: testClient())
    try await Repository.attach(repo, client: testClient())
    let source = try tempDir()
    let file = source.appending(path: "blob")
    try Data((0..<100_000).map { UInt8($0 % 251) }).write(to: file)
    #expect(try await testClient().run(["backup", source.path], repo: repo).exitCode == 0)
    let target = try tempDir()
    #expect(try await testClient().run(["restore", "latest", "--target", target.path], repo: repo).exitCode == 0)
    #expect(try Data(contentsOf: URL(filePath: target.path + file.path)) == Data(contentsOf: file))
}

@Test(.enabled(if: hasMinio, "MinIO absent")) func wrongKeysAreBadCredentials() async throws {
    let server = try await LocalS3()
    let wrong = S3Keys(accessKey: server.keys.accessKey, secretKey: "pas-la-bonne-cle")
    let repo = try repo(server.destination(), wrong)
    await #expect(throws: RepoError.badCredentials) {
        try await Repository.create(repo, client: testClient())
    }
}

@Test(.timeLimit(.minutes(1))) func unreachableServerGivesUp() async throws {
    let destination = Destination.s3(S3Destination(
        endpoint: "http://127.0.0.1:1", bucket: "b", prefix: "p", region: nil, readData: false))
    let repo = try repo(destination, S3Keys(accessKey: "a", secretKey: "b"))
    await #expect(throws: RepoError.unreachable) {
        try await Repository.create(repo, client: testClient(), timeout: .seconds(3))
    }
}

@Test func secretsTravelByEnvironmentOnly() throws {
    let destination = Destination.s3(S3Destination(
        endpoint: "https://s3.example.com/", bucket: "b", prefix: "/mac/docs", region: "eu-west-3", readData: false))
    let repo = try repo(destination, S3Keys(accessKey: "AKID", secretKey: "SECRET"))
    #expect(repo.path == "s3:https://s3.example.com/b/mac/docs")
    #expect(repo.environment == [
        "AWS_ACCESS_KEY_ID": "AKID", "AWS_SECRET_ACCESS_KEY": "SECRET", "AWS_DEFAULT_REGION": "eu-west-3"])
    #expect(!repo.path.contains("SECRET"))
}

@Test func s3WithoutKeysIsRefused() {
    let destination = Destination.s3(S3Destination(
        endpoint: "https://s3.example.com", bucket: "b", prefix: "p", region: nil, readData: false))
    #expect(throws: RepoError.badCredentials) {
        try Repository.resolve(destination, volumes: FakeVolumes(list: []), password: "pw")
    }
}

@Test func commonS3ErrorsAreNamed() {
    #expect(repoError(forS3: "client.BucketExists: The specified bucket does not exist") == .noBucket)
    #expect(repoError(forS3: "dial tcp: lookup s3.exemple.invalid: no such host") == .unknownHost)
    #expect(repoError(forS3: "AuthorizationHeaderMalformed: the region 'x' is wrong") == .wrongRegion)
    #expect(repoError(forS3: "Stat: 403 Forbidden") == .badCredentials)
    #expect(repoError(forS3: "autre chose") == .restic("autre chose"))
}

@Test func connectionTestSaysWhenNoBackupIsThere() {
    #expect(connectionMessage(for: RepoError.notARepository, existing: true)
        == "Connexion réussie, mais aucune sauvegarde à cet endroit.")
    #expect(connectionMessage(for: RepoError.notARepository, existing: false)
        == "Connexion réussie. Le bucket sera créé s'il n'existe pas.")
    #expect(connectionMessage(for: nil, existing: true) == "Sauvegarde trouvée.")
    #expect(connectionMessage(for: RepoError.badCredentials, existing: true) == nil)
}

/// restic retries these for minutes: the reason must survive the timeout.
@Test func wrongBucketOrKeyIsNamedAfterTheTimeout() async throws {
    let server = try await LocalS3()
    defer { server.stop() }
    let client = testClient()
    func attach(_ keys: S3Keys) async throws {
        let repo = try Repository.resolve(server.destination(), volumes: FakeVolumes(list: []), password: "x", s3: keys)
        try await Repository.attach(repo, client: client, timeout: .seconds(6))
    }
    await #expect(throws: RepoError.noBucket) { try await attach(server.keys) }
    await #expect(throws: RepoError.badCredentials) {
        try await attach(S3Keys(accessKey: server.keys.accessKey, secretKey: "mauvaise-cle"))
    }
}
