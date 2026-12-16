import Foundation

public struct Snapshot: Identifiable, Sendable, Hashable {
    public let id: String
    public let time: Date
    public let paths: [String]
}

public struct Node: Identifiable, Sendable, Hashable {
    public var id: String { path }
    public let name: String
    public let path: String
    public let isDirectory: Bool
    public let size: Int64
}

public enum RestoreTarget: Equatable, Sendable { case newFolder(parent: URL), originalLocation }

public enum RestoreError: Error, Equatable { case emptySelection, restic(String) }

/// Escapes glob characters so `--include` matches the name literally.
public func escapePattern(_ path: String) -> String {
    path.reduce(into: "") { result, character in
        if "\\*?[".contains(character) { result.append("\\") }
        result.append(character)
    }
}

public struct Restorer: Sendable {
    private let client: ResticClient
    public init(client: ResticClient) { self.client = client }

    /// Newest first.
    public func snapshots(_ repo: ResticRepo) async throws -> [Snapshot] {
        struct Raw: Decodable { let id: String, time: String, paths: [String] }
        let result = try await checked(["snapshots", "--json"], repo)
        let raw = try JSONDecoder().decode([Raw].self, from: result.lines.first ?? Data("[]".utf8))
        return raw.map { Snapshot(id: $0.id, time: parseDate($0.time), paths: $0.paths) }
            .sorted { $0.time > $1.time }
    }

    /// Direct children of `path`, sorted by name.
    public func list(_ repo: ResticRepo, snapshot: String, path: String) async throws -> [Node] {
        struct Raw: Decodable {
            let message_type: String?, name: String?, path: String?, type: String?, size: Int64?
        }
        let result = try await checked(["ls", "--json", snapshot, path], repo)
        return result.lines.compactMap { line -> Node? in
            guard let raw = try? JSONDecoder().decode(Raw.self, from: line),
                  raw.message_type == "node", let name = raw.name, let child = raw.path,
                  child != path, (child as NSString).deletingLastPathComponent == path
            else { return nil }
            return Node(name: name, path: child, isDirectory: raw.type == "dir", size: raw.size ?? 0)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Returns the folder holding the restored files.
    public func restore(
        _ repo: ResticRepo, snapshot: String, paths: [String], to target: RestoreTarget, now: Date
    ) async throws -> URL {
        // With no --include, restic would restore everything.
        guard !paths.isEmpty else { throw RestoreError.emptySelection }
        switch target {
        case .newFolder(let parent):
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd HH-mm-ss"
            let folder = parent.appending(path: "Restauration Stelly \(formatter.string(from: now))")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let includes = paths.flatMap { ["--include", escapePattern($0)] }
            _ = try await checked(["restore", snapshot, "--target", folder.path] + includes, repo)
            return folder
        case .originalLocation:
            // Restore from each parent folder, so restic never touches system folders above it.
            let groups = Dictionary(grouping: paths) { ($0 as NSString).deletingLastPathComponent }
            for (parent, children) in groups {
                let includes = children.flatMap {
                    ["--include", escapePattern("/" + ($0 as NSString).lastPathComponent)]
                }
                _ = try await checked(
                    ["restore", "\(snapshot):\(parent)", "--target", parent] + includes, repo)
            }
            return URL(filePath: (paths[0] as NSString).deletingLastPathComponent)
        }
    }

    private func checked(_ args: [String], _ repo: ResticRepo) async throws -> ResticResult {
        let result = try await client.run(args, repo: repo)
        guard result.exitCode == 0 else { throw RestoreError.restic(result.stderr) }
        return result
    }
}

private func parseDate(_ text: String) -> Date {
    // restic prints nanoseconds, which the ISO 8601 parser does not accept: keep milliseconds.
    let trimmed = text.replacingOccurrences(
        of: #"(\.\d{3})\d+"#, with: "$1", options: .regularExpression)
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = formatter.date(from: trimmed) { return date }
    formatter.formatOptions = [.withInternetDateTime]
    return formatter.date(from: trimmed) ?? .distantPast
}
