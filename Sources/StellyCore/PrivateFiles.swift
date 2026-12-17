import Foundation

/// App data names hosts, users and paths: readable by the owner only.
func writePrivate(_ data: Data, to file: URL) throws {
    let manager = FileManager.default
    let directory = file.deletingLastPathComponent()
    try manager.createDirectory(
        at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    // Also tightens a folder created by an earlier version.
    try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
    try data.write(to: file, options: .atomic)
    try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
}
