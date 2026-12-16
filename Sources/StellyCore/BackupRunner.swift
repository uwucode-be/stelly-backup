import Foundation

public enum RunError: Error, Equatable {
    case alreadyRunning, recoveryNotExported, sourceContainsRepository, noPassword
}

public actor BackupRunner {
    private let client: ResticClient
    private let secrets: any SecretStore
    private let volumes: any VolumeLocating
    private let journal: Journal
    private var running: Set<UUID> = []
    private var pollInterval = Duration.seconds(2)

    func setPollInterval(_ interval: Duration) { pollInterval = interval }

    public init(client: ResticClient, secrets: any SecretStore,
                volumes: any VolumeLocating, journal: Journal) {
        (self.client, self.secrets, self.volumes, self.journal) = (client, secrets, volumes, journal)
    }

    /// Returns the journal entry and the task with `lastSuccess` / `lastPrune` updated.
    public func run(_ task: BackupTask, trigger: String, now: Date) async throws -> (RunRecord, BackupTask) {
        // Inserted before the first await: the actor is reentrant.
        guard running.insert(task.id).inserted else { throw RunError.alreadyRunning }
        defer { running.remove(task.id) }

        guard task.recoveryExported else { throw RunError.recoveryNotExported }
        guard let password = try secrets.get(task.id) else { throw RunError.noPassword }
        let repo = try Repository.resolve(task.destination, volumes: volumes, password: password)
        // The task's own repository, and any other one Stelly keeps on the same disk.
        let repositories = [repo.path] + (volumes.volume(uuid: task.destination.volumeUUID)
            .map { [$0.url.appending(path: "StellyBackup").path] } ?? [])
        if task.sources.contains(where: { source in repositories.contains { overlaps(source, $0) } }) {
            throw RunError.sourceContainsRepository
        }

        let activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled], reason: "Sauvegarde \(task.name)")
        defer { ProcessInfo.processInfo.endActivity(activity) }

        var task = task
        var record = RunRecord(
            taskID: task.id, taskName: task.name, trigger: trigger, start: now, status: .running)
        try journal.write(record)

        let work = Task { [task, record] in
            var (task, record) = (task, record)
            do {
                try await backup(task, repo: repo, record: &record)
                // Never after a partial run: retention could delete the last complete versions.
                if record.status == .success {
                    try await forget(&task, repo: repo, record: &record, now: now)
                }
            } catch {
                record.status = .failed
                record.errors.append("\(error)")
            }
            return (task, record)
        }
        // A yanked disk can leave restic blocked for good: stop it.
        let watcher = Task {
            while !Task.isCancelled {
                try await Task.sleep(for: pollInterval)
                if volumes.volume(uuid: task.destination.volumeUUID) == nil { work.cancel() }
            }
        }
        defer { watcher.cancel() }
        (task, record) = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }

        if record.status == .failed, Task.isCancelled || work.isCancelled || !repositoryReachable(task, repo) {
            record.status = .interrupted
        }
        record.errors = explanations(record.errors) + record.errors
        record.errors = record.errors.map { $0.replacingOccurrences(of: password, with: "•••") }
        record.end = Date()
        if record.status == .success { task.lastSuccess = record.end }
        try journal.write(record)
        return (record, task)
    }

    private func backup(_ task: BackupTask, repo: ResticRepo, record: inout RunRecord) async throws {
        let present = task.sources.filter { FileManager.default.fileExists(atPath: $0) }
        let missing = task.sources.filter { !present.contains($0) }
        record.errors += missing.map { "Source introuvable : \($0)" }
        guard !present.isEmpty else {
            record.status = .failed
            return
        }

        // Removes only stale locks (dead process or old), e.g. after a yanked disk.
        _ = try await client.run(["unlock"], repo: repo)
        let excludes = task.excludes.flatMap { ["--exclude", $0] }
        let result = try await client.run(
            ["backup", "--json", "--tag", "stelly"] + excludes + ["--"] + present, repo: repo)

        for line in result.lines {
            guard let json = object(line) else { continue }
            if json["message_type"] as? String == "summary" {
                record.filesNew = json["files_new"] as? Int ?? 0
                record.filesChanged = json["files_changed"] as? Int ?? 0
                record.bytesAdded = (json["data_added"] as? NSNumber)?.int64Value ?? 0
            }
        }
        record.errors += errorMessages(result)
        switch result.exitCode {
        case 0: record.status = missing.isEmpty ? .success : .partial
        case 3: record.status = .partial
        default: record.status = .failed
        }
    }

    private func forget(_ task: inout BackupTask, repo: ResticRepo,
                        record: inout RunRecord, now: Date) async throws {
        let prune = task.lastPrune.map { now.timeIntervalSince($0) > 7 * 86400 } ?? true
        var args = ["forget", "--tag", "stelly", "--group-by", "",
                    "--keep-daily", "\(task.retention.daily)",
                    "--keep-weekly", "\(task.retention.weekly)",
                    "--keep-monthly", "\(task.retention.monthly)"]
        if prune { args.append("--prune") }
        let result = try await client.run(args, repo: repo)
        if result.exitCode != 0, Task.isCancelled {
            // The files are saved; only the cleanup was stopped.
            record.errors.append("Nettoyage des anciennes versions interrompu")
        } else if result.exitCode != 0 {
            record.status = .partial
            record.errors.append("Nettoyage des anciennes versions impossible")
            record.errors += errorMessages(result)
        } else if prune {
            task.lastPrune = now
        }
    }

    private func repositoryReachable(_ task: BackupTask, _ repo: ResticRepo) -> Bool {
        volumes.volume(uuid: task.destination.volumeUUID) != nil
            && FileManager.default.fileExists(atPath: repo.path + "/config")
    }
}

private func overlaps(_ source: String, _ repository: String) -> Bool {
    func normalized(_ path: String) -> String {
        let p = URL(filePath: path).resolvingSymlinksInPath().path
        return p.hasSuffix("/") ? p : p + "/"
    }
    // The repository folder may not exist yet, so resolve its parent.
    let repo = URL(filePath: repository)
    let resolved = repo.deletingLastPathComponent().resolvingSymlinksInPath()
        .appending(path: repo.lastPathComponent).path
    let a = normalized(source), b = normalized(resolved)
    return a.hasPrefix(b) || b.hasPrefix(a)
}

/// restic speaks English: put a plain sentence first for the failures a person can act on.
private func explanations(_ errors: [String]) -> [String] {
    let known = [
        ("no space left on device", "Disque plein : sauvegarde arrêtée."),
        ("permission denied", "Accès refusé à certains fichiers."),
        ("operation not permitted", "Accès refusé : vérifiez l'accès complet au disque."),
        ("already locked", "La sauvegarde est verrouillée par une autre opération."),
        ("input/output error", "Erreur de lecture ou d'écriture sur le disque."),
    ]
    let text = errors.joined(separator: "\n").lowercased()
    return known.filter { text.contains($0.0) }.map(\.1)
}

private func object(_ data: Data) -> [String: Any]? {
    try? JSONSerialization.jsonObject(with: data) as? [String: Any]
}

/// restic reports errors as JSON or plain text, on either stream. Keep the last 50.
private func errorMessages(_ result: ResticResult) -> [String] {
    let stderr = result.stderr.split(separator: "\n").map { Data($0.utf8) }
    let messages: [String] = (result.lines + stderr).compactMap { line in
        guard let json = object(line) else {
            return stderr.contains(line) ? String(decoding: line, as: UTF8.self) : nil
        }
        switch json["message_type"] as? String {
        case "error":
            let message = (json["error"] as? [String: Any])?["message"] as? String ?? "erreur"
            return (json["item"] as? String).map { "\($0) : \(message)" } ?? message
        case "exit_error":
            return json["message"] as? String
        default:
            return nil
        }
    }
    return Array(messages.suffix(50))
}
