import Foundation
@testable import StellyCore

/// Everything a test run writes lives here and is removed when the run ends.
private let testRoot: URL = {
    let url = FileManager.default.temporaryDirectory
        .appending(path: "stelly-tests-\(getpid())", directoryHint: .isDirectory)
    try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    atexit { try? FileManager.default.removeItem(at: testRoot) }
    return url.resolvingSymlinksInPath()
}()

func tempDir() throws -> URL {
    let url = testRoot.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

func testClient() -> ResticClient {
    let path = ProcessInfo.processInfo.environment["RESTIC_BINARY"] ?? "/opt/homebrew/bin/restic"
    return ResticClient(binary: URL(filePath: path))
}

struct FakeVolumes: VolumeLocating {
    var list: [Volume]
    func mounted() -> [Volume] { list.filter { FileManager.default.fileExists(atPath: $0.url.path) } }
}

func hdiutil(_ args: [String]) throws -> Data {
    let process = Process()
    process.executableURL = URL(filePath: "/usr/bin/hdiutil")
    process.arguments = args
    let out = Pipe()
    process.standardOutput = out
    process.standardError = FileHandle.nullDevice
    let done = DispatchSemaphore(value: 0)
    process.terminationHandler = { _ in done.signal() }
    try process.run()
    let data = try out.fileHandleForReading.readToEnd() ?? Data()
    done.wait()
    guard process.terminationStatus == 0 else {
        throw CocoaError(.executableLoad, userInfo: [NSLocalizedDescriptionKey: "hdiutil \(args)"])
    }
    return data
}

/// A real APFS volume backed by a throwaway disk image.
final class DiskImage {
    private let image: URL
    private(set) var mount = URL(filePath: "/")
    private(set) var uuid = ""

    init(sizeMB: Int) throws {
        image = try tempDir().appending(path: "disk.dmg")
        let name = "Stelly" + UUID().uuidString.prefix(8)
        _ = try hdiutil(["create", "-size", "\(sizeMB)m", "-fs", "APFS", "-volname", name, image.path])
        try attach()
    }

    func attach(readOnly: Bool = false) throws {
        let data = try hdiutil(["attach", "-plist", "-nobrowse"] + (readOnly ? ["-readonly"] : []) + [image.path])
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        let entities = plist?["system-entities"] as? [[String: Any]] ?? []
        guard let path = entities.compactMap({ $0["mount-point"] as? String }).first else {
            throw CocoaError(.fileNoSuchFile)
        }
        mount = URL(filePath: path, directoryHint: .isDirectory)
        uuid = try mount.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString ?? ""
    }

    func detach() throws { _ = try hdiutil(["detach", mount.path, "-force"]) }

    deinit { try? detach() }
}
