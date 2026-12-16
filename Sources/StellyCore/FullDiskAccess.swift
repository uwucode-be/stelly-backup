import Foundation

/// No public API reports Full Disk Access, so probe a protected file. Only a permission
/// refusal counts as "no"; restic's own read errors remain the real guarantee.
public func hasFullDiskAccess(probe: URL = URL(filePath: NSHomeDirectory())
    .appending(path: "Library/Application Support/com.apple.TCC/TCC.db")) -> Bool {
    let descriptor = open(probe.path, O_RDONLY)
    if descriptor >= 0 {
        close(descriptor)
        return true
    }
    return errno != EPERM && errno != EACCES
}
