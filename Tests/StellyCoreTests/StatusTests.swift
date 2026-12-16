import Foundation
import Testing
@testable import StellyCore

@Test func probeReadableIsTrueAndDeniedIsFalse() throws {
    let file = try tempDir().appending(path: "probe")
    try Data("x".utf8).write(to: file)
    #expect(hasFullDiskAccess(probe: file))
    try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
    #expect(!hasFullDiskAccess(probe: file))
    #expect(hasFullDiskAccess(probe: file.appendingPathExtension("absent")))
}

@Test func allBackedUpNeedsARecentSuccessForEveryTask() {
    let now = Date()
    var task = makeTask(sources: ["/a"])
    func record(_ status: RunStatus, _ age: TimeInterval) -> RunRecord {
        RunRecord(taskID: task.id, taskName: "Docs", trigger: "manuel", start: now - age, status: status)
    }
    #expect(!isAllBackedUp([], records: [], now: now))
    #expect(!isAllBackedUp([task], records: [], now: now))
    task.lastSuccess = now - 3600
    #expect(isAllBackedUp([task], records: [record(.success, 3600)], now: now))
    // Records come newest first: a failure after the success wins.
    #expect(!isAllBackedUp([task], records: [record(.failed, 60), record(.success, 3600)], now: now))
    task.lastSuccess = now - 8 * 86400
    #expect(!isAllBackedUp([task], records: [record(.success, 8 * 86400)], now: now))
}

@Test func externalDisksWithoutUUIDAreNamed() {
    let disks: [(name: String, uuid: String?, isInternal: Bool)] = [
        ("Clé", nil, false), ("T7", "U", false), ("Interne", nil, true)]
    #expect(namesOfUnusableDisks(disks) == ["Clé"])
}
