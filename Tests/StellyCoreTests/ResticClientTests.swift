import Foundation
import Testing
@testable import StellyCore

@Test func initThenSnapshotsIsEmpty() async throws {
    let repo = ResticRepo(path: try tempDir().path, password: "pw")
    #expect(try await testClient().run(["init", "--json"], repo: repo).exitCode == 0)
    let r = try await testClient().run(["snapshots", "--json"], repo: repo)
    #expect(r.exitCode == 0)
    let list = try JSONSerialization.jsonObject(with: r.lines.first ?? Data()) as? [Any]
    #expect(list?.isEmpty == true)
}

@Test func wrongPasswordExits12() async throws {
    let dir = try tempDir().path
    _ = try await testClient().run(["init"], repo: ResticRepo(path: dir, password: "pw"))
    let r = try await testClient().run(["cat", "config"], repo: ResticRepo(path: dir, password: "x"))
    #expect(r.exitCode == 12)
}

@Test func missingRepoExits10() async throws {
    let repo = ResticRepo(path: try tempDir().path, password: "pw")
    #expect(try await testClient().run(["cat", "config"], repo: repo).exitCode == 10)
}

@Test func largeOutputDoesNotDeadlock() async throws {
    let repo = ResticRepo(path: try tempDir().path, password: "pw")
    let source = try tempDir()
    for i in 0..<5000 { try Data("\(i)".utf8).write(to: source.appending(path: "f\(i)")) }
    _ = try await testClient().run(["init"], repo: repo)
    let r = try await testClient().run(["backup", "--json", "-vv", source.path], repo: repo)
    #expect(r.exitCode == 0)
    #expect(r.lines.count > 5000)
}

@Test(.timeLimit(.minutes(1))) func manyConcurrentRunsAllReturn() async throws {
    let repo = ResticRepo(path: try tempDir().path, password: "pw")
    try await withThrowingTaskGroup(of: Int32.self) { group in
        for _ in 0..<60 { group.addTask { try await testClient().run(["version"], repo: repo).exitCode } }
        for try await code in group { #expect(code == 0) }
    }
}
