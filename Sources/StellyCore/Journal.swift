import Foundation

/// One JSON file per run, so a crash can damage at most one entry.
public struct Journal: Sendable {
    let directory: URL
    public init(directory: URL) { self.directory = directory }

    private func url(_ id: UUID) -> URL { directory.appending(path: "\(id.uuidString).json") }

    public func write(_ record: RunRecord) throws {
        try writePrivate(JSONEncoder().encode(record), to: url(record.id))
    }

    public func all() throws -> [RunRecord] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        return try FileManager.default
            .contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .compactMap { try? JSONDecoder().decode(RunRecord.self, from: Data(contentsOf: $0)) }
            .sorted { $0.start > $1.start }
    }

    /// Deletes the given entries; runs still in progress are never removed.
    @discardableResult
    public func remove(ids: Set<UUID>) throws -> Int {
        var count = 0
        for record in try all() where ids.contains(record.id) && record.status != .running {
            try FileManager.default.removeItem(at: url(record.id))
            count += 1
        }
        return count
    }

    /// Call once at launch: nothing can still be running, and entries older than 90 days go.
    public func recover(now: Date) throws {
        for var record in try all() {
            if record.start < now - 90 * 86400 {
                try FileManager.default.removeItem(at: url(record.id))
            } else if record.status == .running {
                record.status = .interrupted
                record.end = now
                try write(record)
            }
        }
    }
}
