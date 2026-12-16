import Foundation

/// The latest report of each disk.
public struct HealthStore: Sendable {
    let directory: URL
    public init(directory: URL) { self.directory = directory }

    public func save(_ report: HealthReport) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(report).write(to: url(report.volumeUUID), options: .atomic)
    }

    public func latest(_ uuid: String) -> HealthReport? {
        guard let data = try? Data(contentsOf: url(uuid)) else { return nil }
        return try? JSONDecoder().decode(HealthReport.self, from: data)
    }

    private func url(_ uuid: String) -> URL { directory.appending(path: "\(uuid).json") }
}
