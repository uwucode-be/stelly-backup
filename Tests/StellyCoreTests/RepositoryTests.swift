import Foundation
import Testing
@testable import StellyCore

private func destination(_ disk: DiskImage) -> Destination {
    .disk(DiskDestination(volumeUUID: disk.uuid, volumeName: disk.mount.lastPathComponent, folder: "StellyBackup/t"))
}

@Test func resolveFindsDiskByUUID() throws {
    let disk = try DiskImage(sizeMB: 50)
    let repo = try Repository.resolve(destination(disk), volumes: SystemVolumes(), password: "pw")
    #expect(repo.path == disk.mount.appending(path: "StellyBackup/t").path)
}

@Test func resolveThrowsVolumeAbsentAfterDetachAndCreatesNothing() throws {
    let disk = try DiskImage(sizeMB: 50)
    let d = destination(disk)
    let mount = disk.mount.path
    try disk.detach()
    #expect(throws: RepoError.volumeAbsent) {
        try Repository.resolve(d, volumes: SystemVolumes(), password: "pw")
    }
    #expect(!FileManager.default.fileExists(atPath: mount))
}

@Test func attachWrongPassword() async throws {
    let dir = try tempDir().path
    try await Repository.create(ResticRepo(path: dir, password: "pw"), client: testClient())
    await #expect(throws: RepoError.wrongPassword) {
        try await Repository.attach(ResticRepo(path: dir, password: "x"), client: testClient())
    }
}

@Test func attachEmptyFolder() async throws {
    let repo = ResticRepo(path: try tempDir().path, password: "pw")
    await #expect(throws: RepoError.notARepository) {
        try await Repository.attach(repo, client: testClient())
    }
}
