import Foundation
import Testing
@testable import StellyCore

private let restorer = Restorer(client: testClient())

private func restoreAll(_ f: Fixture, snapshot: String, _ paths: [String]) async throws -> URL {
    try await restorer.restore(
        f.repo(), snapshot: snapshot, paths: paths, to: .newFolder(parent: tempDir()), now: Date())
}

private func content(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }

/// Foundation decomposes accents; POSIX keeps the exact bytes, like files from a server or git.
private func createExact(_ path: String, _ text: String) {
    let file = fopen(path, "w")!
    fputs(text, file)
    fclose(file)
}

@Test func restoredBytesMatchOriginal() async throws {
    let f = try await Fixture()
    try f.addRandom("blob", megabytes: 3)
    _ = try await f.run()
    let id = try await restorer.snapshots(f.repo())[0].id
    let original = f.source.appending(path: "blob")
    let folder = try await restoreAll(f, snapshot: id, [original.path])
    #expect(folder.lastPathComponent.hasPrefix("Restauration Stelly "))
    let restored = URL(filePath: folder.path + original.path)
    #expect(try Data(contentsOf: restored) == Data(contentsOf: original))
}

@Test func olderSnapshotRestoresOlderContent() async throws {
    var f = try await Fixture()
    try f.add("doc", "version 1")
    f.task = try await f.run(now: Date() - 86400).1
    try f.add("doc", "version 2 plus longue")
    f.task = try await f.run().1
    let snapshots = try await restorer.snapshots(f.repo())
    #expect(snapshots.count == 2)
    #expect(snapshots[0].time > snapshots[1].time)
    let path = f.source.appending(path: "doc").path
    let folder = try await restoreAll(f, snapshot: snapshots[1].id, [path])
    #expect(content(URL(filePath: folder.path + path)) == "version 1")
}

@Test func listShowsOnlyDirectChildren() async throws {
    let f = try await Fixture()
    try FileManager.default.createDirectory(
        at: f.source.appending(path: "sub"), withIntermediateDirectories: false)
    try f.add("sub/deep"); try f.add("top")
    _ = try await f.run()
    let id = try await restorer.snapshots(f.repo())[0].id
    let nodes = try await restorer.list(f.repo(), snapshot: id, path: f.source.path)
    #expect(nodes.map(\.name) == ["sub", "top"])
    #expect(nodes.map(\.isDirectory) == [true, false])
    #expect(try await restorer.list(f.repo(), snapshot: id, path: "/").count == 1)
}

@Test func specialNamesRestoreExactly() async throws {
    let f = try await Fixture()
    for name in ["a[1].txt", "a1.txt", "x*y.txt", "xzy.txt", "q?.txt", "$HOME.txt", "back\\slash"] {
        try f.add(name, name)
    }
    createExact(f.source.path + "/\u{E9}t\u{E9} 2026.txt", "accents")
    _ = try await f.run()
    let id = try await restorer.snapshots(f.repo())[0].id
    let nodes = try await restorer.list(f.repo(), snapshot: id, path: f.source.path)
    #expect(nodes.count == 8)

    for node in nodes where !["a1.txt", "xzy.txt"].contains(node.name) {
        let folder = try await restoreAll(f, snapshot: id, [node.path])
        let restored = try FileManager.default.subpathsOfDirectory(atPath: folder.path)
            .filter { path in
                var isDirectory: ObjCBool = false
                _ = FileManager.default.fileExists(atPath: folder.path + "/" + path, isDirectory: &isDirectory)
                return !isDirectory.boolValue
            }
        #expect(restored.count == 1, "\(node.name): \(restored)")
    }
}

@Test func originalLocationRestoresOnlyTheSelection() async throws {
    let f = try await Fixture()
    try f.add("doc", "bon"); try f.add("other", "avant")
    _ = try await f.run()
    let id = try await restorer.snapshots(f.repo())[0].id
    try f.add("doc", "cassé et plus long"); try f.add("other", "après")
    _ = try await restorer.restore(
        f.repo(), snapshot: id, paths: [f.source.appending(path: "doc").path],
        to: .originalLocation, now: Date())
    #expect(content(f.source.appending(path: "doc")) == "bon")
    #expect(content(f.source.appending(path: "other")) == "après")
}

@Test func emptySelectionThrows() async throws {
    let f = try await Fixture()
    await #expect(throws: RestoreError.emptySelection) {
        try await restorer.restore(
            f.repo(), snapshot: "latest", paths: [], to: .originalLocation, now: Date())
    }
}

@Test func accentedFolderCanBeListedAndRestoredInPlace() async throws {
    let f = try await Fixture()
    let folder = f.source.path + "/D\u{E9}pos\u{E9}"
    mkdir(folder, 0o755)
    createExact(folder + "/re\u{E7}u.txt", "bon")
    _ = try await f.run()
    let id = try await restorer.snapshots(f.repo())[0].id
    let top = try await restorer.list(f.repo(), snapshot: id, path: f.source.path)
    let nodes = try await restorer.list(f.repo(), snapshot: id, path: top[0].path)
    #expect(nodes.count == 1)
    createExact(nodes[0].path, "abîmé et plus long")
    _ = try await restorer.restore(
        f.repo(), snapshot: id, paths: [nodes[0].path], to: .originalLocation, now: Date())
    #expect(content(URL(filePath: nodes[0].path)) == "bon")
}

@Test func originalLocationRestoresSpecialNamesExactly() async throws {
    let f = try await Fixture()
    let names = ["a[1].txt", "x*y.txt", "q?.txt", "back\\slash"]
    for name in names + ["a1.txt", "xzy.txt"] { try f.add(name, "bon") }
    _ = try await f.run()
    let id = try await restorer.snapshots(f.repo())[0].id
    for name in names + ["a1.txt", "xzy.txt"] { try f.add(name, "abîmé et plus long") }
    _ = try await restorer.restore(
        f.repo(), snapshot: id, paths: names.map { f.source.appending(path: $0).path },
        to: .originalLocation, now: Date())
    for name in names { #expect(content(f.source.appending(path: name)) == "bon", "\(name)") }
    for name in ["a1.txt", "xzy.txt"] {
        #expect(content(f.source.appending(path: name)) == "abîmé et plus long", "\(name)")
    }
}
