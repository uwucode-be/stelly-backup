import Foundation

public struct SpawnError: Error, CustomStringConvertible {
    public let code: Int32
    public let path: String
    public var description: String { "Programme introuvable ou non exécutable : \(path) (code \(code))" }
}

struct ProcessResult: Sendable {
    let exitCode: Int32
    let stdout: Data
    let stderr: Data
}

/// Runs a program without `Process` (see `spawn`). Cancelling the task stops the program.
func runProcess(
    _ path: String, _ args: [String], environment: [String], killAfter: Duration = .seconds(10)
) async throws -> ProcessResult {
    let out = Pipe(), err = Pipe()
    let child = Child(try spawn(
        path, args: args, environment: environment,
        out: out.fileHandleForWriting.fileDescriptor,
        err: err.fileHandleForWriting.fileDescriptor))
    try? out.fileHandleForWriting.close()
    try? err.fileHandleForWriting.close()

    return await withTaskCancellationHandler {
        // Drain both pipes concurrently or a full buffer blocks the program.
        async let stdout = readToEnd(out.fileHandleForReading)
        async let stderr = readToEnd(err.fileHandleForReading)
        let (o, e) = await (stdout, stderr)
        return ProcessResult(exitCode: await child.wait(), stdout: o, stderr: e)
    } onCancel: {
        child.stop(killAfter: killAfter)
    }
}

/// `posix_spawn` rather than `Process`, which rewrites accented arguments to decomposed form:
/// restic then no longer matches the file names stored in the repository.
private func spawn(
    _ path: String, args: [String], environment: [String], out: Int32, err: Int32
) throws -> pid_t {
    var actions: posix_spawn_file_actions_t?
    posix_spawn_file_actions_init(&actions)
    defer { posix_spawn_file_actions_destroy(&actions) }
    posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
    posix_spawn_file_actions_adddup2(&actions, out, 1)
    posix_spawn_file_actions_adddup2(&actions, err, 2)

    var attributes: posix_spawnattr_t?
    posix_spawnattr_init(&attributes)
    defer { posix_spawnattr_destroy(&attributes) }
    // Close every other descriptor, and undo signal settings inherited from the app.
    var none = sigset_t(), defaults = sigset_t()
    sigemptyset(&none)
    sigemptyset(&defaults)
    sigaddset(&defaults, SIGINT)
    sigaddset(&defaults, SIGPIPE)
    posix_spawnattr_setsigmask(&attributes, &none)
    posix_spawnattr_setsigdefault(&attributes, &defaults)
    posix_spawnattr_setflags(&attributes, Int16(
        POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))

    var argv = ([path] + args).map { strdup($0) } + [nil]
    var envp = environment.map { strdup($0) } + [nil]
    defer { (argv + envp).forEach { free($0) } }

    var pid = pid_t()
    let code = posix_spawn(&pid, path, &actions, &attributes, &argv, &envp)
    guard code == 0 else { throw SpawnError(code: code, path: path) }
    return pid
}

private final class Child: @unchecked Sendable {
    private let pid: pid_t
    private let lock = NSLock()
    private var reaped = false
    init(_ pid: pid_t) { self.pid = pid }

    func stop(killAfter grace: Duration) {
        signal(SIGINT)
        let (seconds, attoseconds) = grace.components
        DispatchQueue.global().asyncAfter(deadline: .now() + Double(seconds) + Double(attoseconds) / 1e18) {
            self.signal(SIGKILL)
        }
    }

    private func signal(_ number: Int32) {
        lock.withLock { if !reaped { _ = kill(pid, number) } }
    }

    /// Exit code, or 128 + signal number. Waits on a plain queue: `waitpid` blocks.
    func wait() async -> Int32 {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                var status: Int32 = 0
                while waitpid(self.pid, &status, 0) == -1 && errno == EINTR {}
                self.lock.withLock { self.reaped = true }
                let signal = status & 0x7f
                continuation.resume(returning: signal == 0 ? (status >> 8) & 0xff : 128 + signal)
            }
        }
    }
}

private func readToEnd(_ handle: FileHandle) async -> Data {
    await withCheckedContinuation { continuation in
        DispatchQueue.global().async {
            continuation.resume(returning: (try? handle.readToEnd()) ?? Data())
        }
    }
}
