import Foundation

public struct Retention: Codable, Equatable, Sendable {
    public var daily: Int, weekly: Int, monthly: Int
    public init(daily: Int = 7, weekly: Int = 4, monthly: Int = 12) {
        (self.daily, self.weekly, self.monthly) = (daily, weekly, monthly)
    }
}

/// A disk is identified by volume UUID, never by name. `folder` is relative to the volume root.
public struct DiskDestination: Codable, Equatable, Sendable {
    public var volumeUUID: String
    public var volumeName: String
    public var folder: String
    public init(volumeUUID: String, volumeName: String, folder: String) {
        (self.volumeUUID, self.volumeName, self.folder) = (volumeUUID, volumeName, folder)
    }
}

public struct BackupTask: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var sources: [String]
    public var excludes: [String]
    public var destination: DiskDestination
    public var retention: Retention
    public var recoveryExported: Bool
    public var lastSuccess: Date?
    public var lastPrune: Date?
    // Added by delivery 2: optional, so earlier configurations still load.
    public var schedule: Schedule?
    public var runOnConnect: Bool?
    public var staleAfterDays: Int?
    public var lastCheck: Date?
    public var checkPart: Int?

    public init(id: UUID = UUID(), name: String, sources: [String],
                excludes: [String] = [".Trash", ".DS_Store", "Library/Caches"],
                destination: DiskDestination, retention: Retention = Retention(),
                recoveryExported: Bool = false) {
        self.id = id
        self.name = name
        self.sources = sources
        self.excludes = excludes
        self.destination = destination
        self.retention = retention
        self.recoveryExported = recoveryExported
    }
}

public enum RunStatus: String, Codable, Sendable { case running, success, partial, failed, interrupted }

public struct RunRecord: Codable, Identifiable, Sendable {
    public var id = UUID()
    public var taskID: UUID
    public var taskName: String
    public var trigger: String
    public var start: Date
    public var end: Date?
    public var status: RunStatus
    public var filesNew = 0
    public var filesChanged = 0
    public var bytesAdded: Int64 = 0
    public var errors: [String] = []
    /// Summary of the disk check done before this run.
    public var health: String?

    public init(taskID: UUID, taskName: String, trigger: String, start: Date, status: RunStatus) {
        self.taskID = taskID
        self.taskName = taskName
        self.trigger = trigger
        self.start = start
        self.status = status
    }
}
