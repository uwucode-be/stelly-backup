import Foundation

public struct ConfigStore: Sendable {
    let file: URL
    public init(directory: URL) { file = directory.appending(path: "tasks.json") }

    /// A missing file means no tasks; an unreadable one throws so it is never overwritten.
    public func load() throws -> [BackupTask] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        return try JSONDecoder().decode([BackupTask].self, from: Data(contentsOf: file))
    }

    private static let lock = NSLock()

    /// Read, change and write as one step: the app and the coordinator both write.
    @discardableResult
    public func update(_ change: (inout [BackupTask]) -> Void) throws -> [BackupTask] {
        try Self.lock.withLock {
            var tasks = try load()
            change(&tasks)
            try save(tasks)
            return tasks
        }
    }

    public func save(_ tasks: [BackupTask]) throws {
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(tasks).write(to: file, options: .atomic)
    }
}
