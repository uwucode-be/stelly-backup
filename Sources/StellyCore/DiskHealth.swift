import Foundation

public enum CheckState: String, Codable, Sendable { case ok, bad, unavailable }

public struct HealthReport: Codable, Equatable, Sendable {
    public var volumeUUID: String
    public var date: Date
    public var fileSystem: CheckState
    public var write: CheckState
    public var smart: CheckState
    public var freeRatio: Double
    public var writeMBps: Double?
    public var messages: [String]

    public var summary: String {
        messages.isEmpty ? "Disque correct" : messages.joined(separator: " ")
    }

    /// Only proven damage forbids writing; "could not check" does not.
    public var canWrite: Bool { fileSystem != .bad && write != .bad }
}

public struct DiskHealth: Sendable {
    var diskutil: String
    public init(diskutil: String = "/usr/sbin/diskutil") { self.diskutil = diskutil }

    public func check(_ volume: Volume, now: Date) async -> HealthReport {
        var messages: [String] = []
        let fileSystem = await verify(volume, messages: &messages)
        let (write, speed) = probe(volume, messages: &messages)
        let smart = await smartStatus(volume)
        if smart == .bad { messages.append("Le disque signale une panne matérielle (SMART).") }

        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityKey, .volumeTotalCapacityKey]
        let values = try? URL(filePath: volume.url.path).resourceValues(forKeys: keys)
        let total = values?.volumeTotalCapacity ?? 0
        let ratio = total > 0 ? Double(values?.volumeAvailableCapacity ?? 0) / Double(total) : 0
        if total > 0, ratio < 0.1 { messages.append("Moins de 10 % d'espace libre.") }

        return HealthReport(
            volumeUUID: volume.uuid, date: now, fileSystem: fileSystem, write: write,
            smart: smart, freeRatio: ratio, writeMBps: speed, messages: messages)
    }

    private func output(_ args: [String]) async -> Data? {
        try? await runProcess(diskutil, args, environment: ["PATH=/usr/bin:/bin:/usr/sbin:/sbin"]).stdout
    }

    private func verify(_ volume: Volume, messages: inout [String]) async -> CheckState {
        let text = String(decoding: await output(["verifyVolume", volume.url.path]) ?? Data(), as: UTF8.self)
        let codes = text.matches(of: /File system check exit code is (\d+)/).map { String($0.1) }
        if codes.isEmpty {
            messages.append("Le système de fichiers n'a pas pu être vérifié.")
            return .unavailable
        }
        if codes.allSatisfy({ $0 == "0" }) { return .ok }
        messages.append("Le système de fichiers contient des erreurs : réparez-le avec Utilitaire de disque.")
        return .bad
    }

    private func smartStatus(_ volume: Volume) async -> CheckState {
        guard let data = await output(["info", "-plist", volume.url.path]),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let status = (plist as? [String: Any])?["SMARTStatus"] as? String
        else { return .unavailable }
        return status == "Verified" ? .ok : status == "Failing" ? .bad : .unavailable
    }

    /// Writes 8 MB, forces it to the disk, reads it back without the cache.
    private func probe(_ volume: Volume, messages: inout [String]) -> (CheckState, Double?) {
        let own = volume.url.appending(path: "StellyBackup")
        let folder = FileManager.default.fileExists(atPath: own.path) ? own : volume.url
        let path = folder.appending(path: ".stelly-probe-\(UUID().uuidString)").path
        var bytes = [UInt8](repeating: 0, count: 8_000_000)
        arc4random_buf(&bytes, bytes.count)

        let descriptor = open(path, O_CREAT | O_EXCL | O_RDWR, 0o600)
        guard descriptor >= 0 else { return failure(errno, messages: &messages) }
        defer {
            close(descriptor)
            unlink(path)
        }
        let start = Date()
        var done = 0
        while done < bytes.count {
            let written = bytes.withUnsafeBytes { pwrite(descriptor, $0.baseAddress! + done, $0.count - done, off_t(done)) }
            if written <= 0 { return failure(errno, messages: &messages) }
            done += written
        }
        if fcntl(descriptor, F_FULLFSYNC) != 0, fsync(descriptor) != 0 {
            return failure(errno, messages: &messages)
        }
        let seconds = max(Date().timeIntervalSince(start), 0.001)

        _ = fcntl(descriptor, F_NOCACHE, 1)
        var back = [UInt8](repeating: 0, count: bytes.count)
        done = 0
        while done < back.count {
            let count = back.withUnsafeMutableBytes { pread(descriptor, $0.baseAddress! + done, $0.count - done, off_t(done)) }
            if count <= 0 { return failure(errno, messages: &messages) }
            done += count
        }
        guard back == bytes else {
            messages.append("Les données relues diffèrent de celles écrites : disque défaillant.")
            return (.bad, nil)
        }
        return (.ok, 8 / seconds)
    }

    private func failure(_ code: Int32, messages: inout [String]) -> (CheckState, Double?) {
        switch code {
        case ENOSPC, EDQUOT:
            messages.append("Disque plein : test d'écriture impossible.")
            return (.unavailable, nil)
        case EACCES, EPERM:
            messages.append("Test d'écriture refusé (autorisations).")
            return (.unavailable, nil)
        default:
            messages.append("Écriture impossible sur le disque : \(String(cString: strerror(code))).")
            return (.bad, nil)
        }
    }
}
