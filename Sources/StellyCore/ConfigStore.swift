import Foundation

public struct ConfigStore: Sendable {
    let file: URL
    public init(directory: URL) { file = directory.appending(path: "tasks.json") }

    /// A missing file means no tasks; an unreadable one throws so it is never overwritten.
    public func load() throws -> [BackupTask] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        return try JSONDecoder().decode([BackupTask].self, from: Data(contentsOf: file))
    }

    public func save(_ tasks: [BackupTask]) throws {
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(tasks).write(to: file, options: .atomic)
    }
}
