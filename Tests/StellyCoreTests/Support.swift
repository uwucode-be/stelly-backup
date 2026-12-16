import Foundation
@testable import StellyCore

func tempDir() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appending(path: "stelly-" + UUID().uuidString, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url.resolvingSymlinksInPath()
}

func testClient() -> ResticClient {
    let path = ProcessInfo.processInfo.environment["RESTIC_BINARY"] ?? "/opt/homebrew/bin/restic"
    return ResticClient(binary: URL(filePath: path))
}
