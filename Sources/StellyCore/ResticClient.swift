import Foundation

public struct ResticRepo: Sendable {
    public let path: String
    public let password: String
    /// Extra variables the storage needs, such as S3 keys.
    public let environment: [String: String]
    public init(path: String, password: String, environment: [String: String] = [:]) {
        (self.path, self.password, self.environment) = (path, password, environment)
    }
}

public struct ResticResult: Sendable {
    public let exitCode: Int32
    public let lines: [Data]
    public let stderr: String
}

public struct ResticClient: Sendable {
    public let binary: URL
    /// Grace between SIGINT and SIGKILL when a run is stopped.
    public var killAfter = Duration.seconds(10)
    public init(binary: URL) { self.binary = binary }

    /// Secrets travel by environment only, never as process arguments.
    public func run(_ args: [String], repo: ResticRepo) async throws -> ResticResult {
        let environment = [
            "RESTIC_REPOSITORY=" + repo.path,
            "RESTIC_PASSWORD=" + repo.password,
            "HOME=" + NSHomeDirectory(),
            "TMPDIR=" + (ProcessInfo.processInfo.environment["TMPDIR"] ?? "/tmp"),
            "PATH=/usr/bin:/bin",
        ] + repo.environment.map { "\($0.key)=\($0.value)" }
        let result = try await runProcess(
            binary.path, args, environment: environment, killAfter: killAfter)
        return ResticResult(
            exitCode: result.exitCode,
            lines: result.stdout.split(separator: UInt8(ascii: "\n")).map { Data($0) },
            stderr: String(decoding: result.stderr, as: UTF8.self))
    }
}
