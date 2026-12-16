import Foundation
import Testing
@testable import StellyCore

/// A stand-in for diskutil printing the given verification and SMART lines.
private func fakeDiskutil(exitLine: String = "File system check exit code is 0",
                          smart: String = "Not Supported") throws -> String {
    let script = try tempDir().appending(path: "diskutil")
    try Data("""
    #!/bin/sh
    if [ "$1" = verifyVolume ]; then
        echo "Verifying allocated space"
        echo "\(exitLine)"
    else
        echo '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>'
        echo '<key>SMARTStatus</key><string>\(smart)</string></dict></plist>'
    fi
    """.utf8).write(to: script)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
    return script.path
}

private func folderVolume() throws -> Volume { Volume(uuid: "FAKE", name: "Fake", url: try tempDir()) }

private func check(_ volume: Volume, diskutil: String) async -> HealthReport {
    await DiskHealth(diskutil: diskutil).check(volume, now: Date())
}

@Test func cleanDiskCanWrite() async throws {
    let report = await check(try folderVolume(), diskutil: try fakeDiskutil(smart: "Verified"))
    #expect(report.fileSystem == .ok && report.write == .ok && report.smart == .ok)
    #expect(report.canWrite)
    #expect((report.writeMBps ?? 0) > 0)
    #expect(report.freeRatio > 0)
}

@Test func fsckErrorsForbidWriting() async throws {
    let report = await check(
        try folderVolume(), diskutil: try fakeDiskutil(exitLine: "File system check exit code is 8"))
    #expect(report.fileSystem == .bad)
    #expect(!report.canWrite)
    #expect(!report.messages.isEmpty)
}

@Test func missingExitLineIsUnavailableNotOk() async throws {
    let report = await check(try folderVolume(), diskutil: try fakeDiskutil(exitLine: "Unable to unmount"))
    #expect(report.fileSystem == .unavailable)
    #expect(report.canWrite)
}

@Test func smartNotSupportedIsUnavailable() async throws {
    let volume = try folderVolume()
    #expect(await check(volume, diskutil: try fakeDiskutil()).smart == .unavailable)
    #expect(await check(volume, diskutil: try fakeDiskutil(smart: "Failing")).smart == .bad)
}

@Test func fullDiskIsNotReportedBroken() async throws {
    let disk = try DiskImage(sizeMB: 50)
    let filler = disk.mount.appending(path: "filler")
    FileManager.default.createFile(atPath: filler.path, contents: nil)
    let handle = try FileHandle(forWritingTo: filler)
    let block = Data(count: 1_000_000)
    while (try? handle.write(contentsOf: block)) != nil {}
    try? handle.close()
    let report = await check(volume(of: disk), diskutil: try fakeDiskutil())
    #expect(report.write == .unavailable)
    #expect(report.canWrite)
    #expect(report.messages.contains { $0.hasPrefix("Disque plein") }, "\(report.messages)")
}

@Test func readOnlyVolumeForbidsWriting() async throws {
    let disk = try DiskImage(sizeMB: 50)
    try disk.detach()
    try disk.attach(readOnly: true)
    let report = await check(volume(of: disk), diskutil: try fakeDiskutil())
    #expect(report.write == .bad)
    #expect(!report.canWrite)
}

@Test func probeFileNeverLeftBehind() async throws {
    let volume = try folderVolume()
    _ = await check(volume, diskutil: try fakeDiskutil())
    #expect(try FileManager.default.contentsOfDirectory(atPath: volume.url.path).isEmpty)
}

@Test func healthStoreKeepsTheLatestReport() async throws {
    let store = HealthStore(directory: try tempDir())
    #expect(store.latest("FAKE") == nil)
    let report = await check(try folderVolume(), diskutil: try fakeDiskutil())
    try store.save(report)
    #expect(store.latest("FAKE") == report)
}

@Test func realDiskutilVerifiesAnImage() async throws {
    let disk = try DiskImage(sizeMB: 50)
    let report = await DiskHealth().check(volume(of: disk), now: Date())
    #expect(report.fileSystem == .ok, "\(report.messages)")
    #expect(report.write == .ok)
}

@Test func damagedFileSystemIsNotWrittenTo() async throws {
    let report = await check(
        try folderVolume(), diskutil: try fakeDiskutil(exitLine: "File system check exit code is 8"))
    #expect(report.write == .unavailable)
    #expect(report.writeMBps == nil)
    #expect(!report.canWrite)
}

@Test func vanishedDiskIsNotReportedBroken() async throws {
    let gone = Volume(uuid: "FAKE", name: "Gone", url: URL(filePath: "/nulle/part"))
    let report = await check(gone, diskutil: try fakeDiskutil())
    #expect(report.write == .unavailable)
    #expect(report.canWrite)
}

@Test(.timeLimit(.minutes(1))) func hungDiskutilIsAbandoned() async throws {
    let script = try tempDir().appending(path: "diskutil")
    try Data("#!/bin/sh\nexec sleep 120\n".utf8).write(to: script)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
    let health = DiskHealth(diskutil: script.path, verifyTimeout: .seconds(1), infoTimeout: .seconds(1))
    let report = await health.check(try folderVolume(), now: Date())
    #expect(report.fileSystem == .unavailable)
}
