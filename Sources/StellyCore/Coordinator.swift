import Foundation

public enum Trigger: String, Sendable { case manual = "manuel", schedule = "planning", connect = "branchement" }

public enum CoordinatorError: Error, Equatable { case unhealthyDisk, unknownTask, stopped }

/// Decides what runs and when. One job at a time: health checks and backups never overlap.
public actor Coordinator {
    public enum Event: Sendable {
        case started(UUID)
        case finished(RunRecord)
        case health(HealthReport)
        case refused(UUID, any Error)
    }

    public nonisolated let events: AsyncStream<Event>
    private let emit: AsyncStream<Event>.Continuation
    private let runner: BackupRunner
    private let store: ConfigStore
    private let journal: Journal
    private let healthStore: HealthStore
    private let volumes: any VolumeLocating
    private let health: @Sendable (Volume, Date) async -> HealthReport

    /// Designated disks currently plugged in, and the report made since each was plugged in.
    private var connected: Set<String> = []
    private var reports: [String: HealthReport] = [:]
    /// Bumped at every arrival and departure, to discard answers about an earlier connection.
    private var generation: [String: Int] = [:]
    private var queued: Set<UUID> = []
    private var jobs: [UUID: Task<Void, Never>] = [:]
    private var last: Task<Void, Never>?
    private var stopped = false
    /// Unreachable servers are not journalled, so their retries are spaced here.
    private var waiting: [UUID: (misses: Int, until: Date)] = [:]

    public init(runner: BackupRunner, store: ConfigStore, journal: Journal, healthStore: HealthStore,
                volumes: any VolumeLocating,
                health: @escaping @Sendable (Volume, Date) async -> HealthReport) {
        (events, emit) = AsyncStream.makeStream()
        (self.runner, self.store, self.journal) = (runner, store, journal)
        (self.healthStore, self.volumes, self.health) = (healthStore, volumes, health)
    }

    public func volumesChanged(now: Date) {
        let tasks = (try? store.load()) ?? []
        let designated = Set(tasks.compactMap(\.destination.diskUUID))
        let present = designated.intersection(volumes.mounted().map(\.uuid))
        let departed = connected.subtracting(present)
        let arrived = present.subtracting(connected)
        for uuid in departed { reports[uuid] = nil }
        for uuid in departed.union(arrived) { generation[uuid, default: 0] += 1 }
        connected = present
        for uuid in arrived {
            enqueue { await self.checkHealth(uuid, now: now) }
            for task in tasks where task.destination.diskUUID == uuid && task.runOnConnect == true {
                if let success = task.lastSuccess, now.timeIntervalSince(success) < 3600 { continue }
                schedule(task, trigger: .connect, now: now)
            }
        }
    }

    public func tick(now: Date) {
        let records = (try? journal.all()) ?? []
        let mounted = Set(volumes.mounted().map(\.uuid))
        for task in (try? store.load()) ?? []
        where task.destination.diskUUID.map(mounted.contains) != false
            && waiting[task.id].map({ now >= $0.until }) != false
            && isDue(task, records: records, now: now, calendar: .current) {
            schedule(task, trigger: .schedule, now: now)
        }
    }

    /// Waits for the run and throws why it could not start.
    public func backupNow(_ taskID: UUID, now: Date) async throws {
        guard !stopped else { throw CoordinatorError.stopped }
        guard queued.insert(taskID).inserted else { throw RunError.alreadyRunning }
        let previous = last
        let job = Task {
            await previous?.value
            defer { self.queued.remove(taskID) }
            try await self.perform(taskID, trigger: .manual, now: now)
        }
        track(Task { await withTaskCancellationHandler { _ = await job.result } onCancel: { job.cancel() } })
        try await job.value
    }

    /// Waits until nothing is queued.
    public func idle() async {
        // Remove here too: awaiting a finished task may not suspend, so relying on
        // the cleanup task alone would spin and starve it.
        while let (id, job) = jobs.first {
            await job.value
            jobs[id] = nil
        }
    }

    public func stopAll() async {
        stopped = true
        jobs.values.forEach { $0.cancel() }
        await idle()
    }

    private func schedule(_ task: BackupTask, trigger: Trigger, now: Date) {
        guard task.recoveryExported, !task.sources.isEmpty, queued.insert(task.id).inserted else { return }
        enqueue {
            do {
                try await self.perform(task.id, trigger: trigger, now: now)
                await self.reached(task.id)
            } catch RepoError.unreachable {
                await self.missed(task.id, now: now)
            } catch CoordinatorError.unhealthyDisk, RepoError.volumeAbsent {
                // The health event already tells why; an absent disk or server just waits.
            } catch {
                await self.report(.refused(task.id, error))
            }
            await self.done(task.id)
        }
    }

    private func enqueue(_ work: @escaping @Sendable () async -> Void) {
        guard !stopped else { return }
        let previous = last
        track(Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            await work()
        })
    }

    private func track(_ job: Task<Void, Never>) {
        let id = UUID()
        jobs[id] = job
        last = job
        Task {
            await job.value
            self.jobs[id] = nil
        }
    }

    private func done(_ id: UUID) { queued.remove(id) }
    private func reached(_ id: UUID) { waiting[id] = nil }
    private func missed(_ id: UUID, now: Date) {
        let misses = waiting[id]?.misses ?? 0
        waiting[id] = (misses + 1, now.addingTimeInterval([300, 900, 3600][min(misses, 2)]))
    }
    private func report(_ event: Event) { emit.yield(event) }

    /// Once per connection.
    @discardableResult
    private func checkHealth(_ uuid: String, now: Date) async -> HealthReport? {
        guard let volume = volumes.volume(uuid: uuid) else { return nil }
        if let report = reports[uuid] { return report }
        let connection = generation[uuid]
        let report = await health(volume, now)
        // Pulled (or replugged) during the check: the answer says nothing about the disk now.
        guard generation[uuid] == connection, volumes.volume(uuid: uuid) != nil else {
            if volumes.volume(uuid: uuid) == nil { connected.remove(uuid) }
            return nil
        }
        reports[uuid] = report
        try? healthStore.save(report)
        emit.yield(.health(report))
        return report
    }

    private func perform(_ taskID: UUID, trigger: Trigger, now: Date) async throws {
        // Read again: the task may have been edited while waiting.
        guard let task = try store.load().first(where: { $0.id == taskID }) else {
            throw CoordinatorError.unknownTask
        }
        var summary: String?
        // Only disks are checked before being written to.
        if let uuid = task.destination.diskUUID {
            guard let report = await checkHealth(uuid, now: now) else { throw RepoError.volumeAbsent }
            guard report.canWrite else { throw CoordinatorError.unhealthyDisk }
            summary = report.summary
        }

        emit.yield(.started(taskID))
        let (record, updated) = try await runner.run(
            task, trigger: trigger.rawValue, now: now, health: summary)
        try store.update { list in
            guard let i = list.firstIndex(where: { $0.id == taskID }) else { return }
            list[i].lastSuccess = updated.lastSuccess
            list[i].lastPrune = updated.lastPrune
            list[i].lastCheck = updated.lastCheck
            list[i].checkPart = updated.checkPart
        }
        emit.yield(.finished(record))
    }
}
