import Foundation

public struct ResticRepo: Sendable {
    public let path: String
    public let password: String
    public init(path: String, password: String) {
        self.path = path
        self.password = password
    }
}

public struct ResticResult: Sendable {
    public let exitCode: Int32
    public let lines: [Data]
    public let stderr: String
}

public struct ResticClient: Sendable {
    public let binary: URL
    public init(binary: URL) { self.binary = binary }

    /// Secrets travel by environment only, never as process arguments.
    public func run(_ args: [String], repo: ResticRepo) async throws -> ResticResult {
        let process = Process()
        process.executableURL = binary
        process.arguments = args
        let parent = ProcessInfo.processInfo.environment
        process.environment = [
            "RESTIC_REPOSITORY": repo.path,
            "RESTIC_PASSWORD": repo.password,
            "HOME": NSHomeDirectory(),
            "TMPDIR": parent["TMPDIR"] ?? "/tmp",
            "PATH": "/usr/bin:/bin",
        ]
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice
        // Not waitUntilExit(): it spins a run loop and can miss the exit on a concurrency thread.
        let (exited, exit) = AsyncStream<Void>.makeStream()
        process.terminationHandler = { _ in exit.finish() }
        try process.run()

        let box = ProcessBox(process)
        return await withTaskCancellationHandler {
            // Drain both pipes concurrently or a full buffer blocks restic.
            async let stdout = readToEnd(out.fileHandleForReading)
            async let stderr = readToEnd(err.fileHandleForReading)
            let (o, e) = await (stdout, stderr)
            // Detached: a cancelled task must still wait for restic to stop.
            await Task.detached { for await _ in exited {} }.value
            return ResticResult(
                exitCode: box.process.terminationStatus,
                lines: o.split(separator: UInt8(ascii: "\n")).map { Data($0) },
                stderr: String(decoding: e, as: UTF8.self))
        } onCancel: {
            box.process.interrupt()
        }
    }
}

private final class ProcessBox: @unchecked Sendable {
    let process: Process
    init(_ process: Process) { self.process = process }
}

private func readToEnd(_ handle: FileHandle) async -> Data {
    await withCheckedContinuation { continuation in
        DispatchQueue.global().async {
            continuation.resume(returning: (try? handle.readToEnd()) ?? Data())
        }
    }
}
