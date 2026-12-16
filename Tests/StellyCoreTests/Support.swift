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

let minioPath = "/opt/homebrew/bin/minio"

/// A throwaway S3 server on this Mac.
final class LocalS3: @unchecked Sendable {
    let endpoint: String
    let keys = S3Keys(accessKey: "stellytest", secretKey: "stelly-cle-secrete-de-test")
    private var process = Process()
    private let port = Int.random(in: 20000...60000)
    private let data: URL

    init() async throws {
        endpoint = "http://127.0.0.1:\(port)"
        data = try tempDir()
        try await start()
    }

    /// Also restarts a stopped server on the same data.
    func start() async throws {
        process = Process()
        process.executableURL = URL(filePath: minioPath)
        process.arguments = ["server", "--quiet", "--address", "127.0.0.1:\(port)",
                             "--console-address", "127.0.0.1:\(port + 1)", data.path]
        process.environment = ["MINIO_ROOT_USER": keys.accessKey, "MINIO_ROOT_PASSWORD": keys.secretKey,
                               "HOME": NSHomeDirectory()]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        // "Alive" comes before "ready": an unsigned request is refused (403) only once ready.
        let root = URL(string: endpoint + "/")!
        for _ in 0..<300 {
            if let response = try? await URLSession.shared.data(from: root).1 as? HTTPURLResponse,
               response.statusCode == 403 { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw CocoaError(.executableLoad)
    }

    func destination(prefix: String = "mac", readData: Bool = false) -> Destination {
        .s3(S3Destination(endpoint: endpoint, bucket: "stelly-tests", prefix: prefix,
                          region: nil, readData: readData))
    }

    func stop() { if process.isRunning { process.terminate() } }
    deinit { stop() }
}
