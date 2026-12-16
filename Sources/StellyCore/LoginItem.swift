import Foundation

/// A classic LaunchAgent file. `SMAppService` would pin the exact build that registered
/// it: without an Apple team identifier, the next update could no longer start.
public struct LoginItem: Sendable {
    public static let label = "local.stelly.backup.login"
    public let file: URL

    public init(directory: URL = URL.libraryDirectory.appending(path: "LaunchAgents")) {
        file = directory.appending(path: "\(Self.label).plist")
    }

    public var isEnabled: Bool { FileManager.default.fileExists(atPath: file.path) }

    /// Takes effect at the next login: starts the app, and restarts it after a crash only.
    public func enable(executable: String) throws {
        let plist: [String: Any] = [
            "Label": Self.label,
            "ProgramArguments": [executable],
            "RunAtLoad": true,
            "KeepAlive": ["SuccessfulExit": false],
            "ProcessType": "Interactive",
            "LimitLoadToSessionType": "Aqua",
        ]
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: file, options: .atomic)
    }

    public func disable() throws {
        if isEnabled { try FileManager.default.removeItem(at: file) }
    }
}
