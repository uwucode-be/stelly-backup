import Foundation

public enum RunError: Error, Equatable {
    case alreadyRunning, recoveryNotExported, sourceContainsRepository, noPassword, keychainLocked
}

public actor BackupRunner {
    private let client: ResticClient
    private let secrets: any SecretStore
    private let volumes: any VolumeLocating
    private let journal: Journal
    private var running: Set<UUID> = []
    private var pollInterval = Duration.seconds(2)
    private let s3Secrets: any SecretStore
    private var remoteTimeout = Duration.seconds(60)
    private let smbSecrets: any SecretStore
    private let shares: any ShareMounting
    private var probeInterval = Duration.seconds(300)

    func setPollInterval(_ interval: Duration) { pollInterval = interval }
    func setRemoteTimeout(_ timeout: Duration) { remoteTimeout = timeout }
    func setRemoteProbe(every: Duration, timeout: Duration) {
        (probeInterval, remoteTimeout) = (every, timeout)
    }

    public init(client: ResticClient, secrets: any SecretStore,
                volumes: any VolumeLocating, journal: Journal,
                s3Secrets: any SecretStore = KeychainStore(service: "local.stelly.backup.s3"),
                smbSecrets: any SecretStore = KeychainStore(service: "local.stelly.backup.smb"),
                shares: any ShareMounting = SystemShares()) {
        (self.client, self.secrets, self.volumes, self.journal) = (client, secrets, volumes, journal)
        self.s3Secrets = s3Secrets
        (self.smbSecrets, self.shares) = (smbSecrets, shares)
    }

    /// Returns the journal entry and the task with `lastSuccess` / `lastPrune` updated.
    public func run(
        _ task: BackupTask, trigger: String, now: Date, health: String? = nil
    ) async throws -> (RunRecord, BackupTask) {
        // Inserted before the first await: the actor is reentrant.
        guard running.insert(task.id).inserted else { throw RunError.alreadyRunning }
        defer { running.remove(task.id) }

        guard task.recoveryExported else { throw RunError.recoveryNotExported }
        let password: String
        let repo: ResticRepo
        var keys: S3Keys?
        var smbPassword: String?
        var share: URL?
        do {
            // An automatic run must not sit behind a password window nobody sees.
            if trigger != "manuel", secrets.needsAuthorization(task.id) { throw RunError.keychainLocked }
            guard let stored = try secrets.get(task.id) else { throw RunError.noPassword }
            password = stored
            if case .s3 = task.destination {
                if trigger != "manuel", s3Secrets.needsAuthorization(task.id) { throw RunError.keychainLocked }
                keys = try s3Secrets.s3Keys(for: task.id)
                guard keys != nil else { throw RunError.noPassword }
            }
            if case .smb(let smb) = task.destination {
                if trigger != "manuel", smbSecrets.needsAuthorization(task.id) { throw RunError.keychainLocked }
                smbPassword = try smbSecrets.get(task.id)
                guard let smbPassword else { throw RunError.noPassword }
                // An absent server only waits, like an absent disk: nothing is journalled.
                share = try await shares.mountPoint(smb, password: smbPassword)
            }
            repo = try resolve(task, password: stored, s3: keys, share: share)
        } catch let error as RunError {
            try refuse(task, trigger: trigger, now: now, because: refusal(error))
            throw error
        } catch RepoError.badShareCredentials {
            try refuse(task, trigger: trigger, now: now, because: explanation(RepoError.badShareCredentials))
            throw RepoError.badShareCredentials
        }

        let activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled], reason: "Sauvegarde \(task.name)")
        defer { ProcessInfo.processInfo.endActivity(activity) }

        var task = task
        var record = RunRecord(
            taskID: task.id, taskName: task.name, trigger: trigger, start: now, status: .running)
        record.health = health
        try journal.write(record)

        let work = Task { [task, record] in
            var (task, record) = (task, record)
            do {
                if case .s3 = task.destination { try await reach(repo) }
                try await backup(task, repo: repo, record: &record)
                // Never after a partial run, or a check that failed or did not finish:
                // retention could delete the last good versions.
                if record.status == .success,
                   try await verify(&task, repo: repo, share: share, record: &record, now: now) {
                    try await forget(&task, repo: repo, record: &record, now: now)
                }
            } catch {
                record.status = .failed
                record.errors.append(explanation(error))
            }
            return (task, record)
        }
        // A yanked disk can leave restic blocked for good: stop it.
        let watcher = Task {
            while !Task.isCancelled {
                try await Task.sleep(for: pollInterval)
                if vanished(task.destination, share: share) { work.cancel() }
            }
        }
        defer { watcher.cancel() }
        // So can a server that goes silent: ask again while it runs, and give up after two misses.
        let probe = Task { () -> Bool in
            guard case .s3 = task.destination else { return false }
            var misses = 0
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: probeInterval)
                    try await reach(repo)
                    misses = 0
                } catch RepoError.unreachable {
                    if Task.isCancelled { break }
                    misses += 1
                    if misses == 2 {
                        work.cancel()
                        return true
                    }
                } catch {}
            }
            return false
        }
        (task, record) = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }

        probe.cancel()
        if await probe.value, record.status != .success {
            record.status = .failed
            record.errors.removeAll { $0 == unreachable }
            record.errors.insert(unreachable, at: 0)
        }

        // The verdict of the check comes first, ahead of restic's lines and their explanations.
        let headlines = record.errors.filter { $0 == corrupted || $0 == unchecked }
        let others = record.errors.filter { $0 != corrupted && $0 != unchecked }
        record.errors = headlines + explanations(others) + others
        if record.status == .failed, record.errors.first != unreachable,
           Task.isCancelled || work.isCancelled || !repositoryReachable(task, repo, share: share) {
            record.status = .interrupted
        }
        let secretValues = [password, keys?.secretKey, smbPassword].compactMap { $0 }
        record.errors = record.errors.map { line in
            secretValues.reduce(line) { $0.replacingOccurrences(of: $1, with: "•••") }
        }
        record.end = Date()
        if record.status == .success { task.lastSuccess = record.end }
        try journal.write(record)
        return (record, task)
    }

    /// A silent server would keep restic retrying for many minutes: ask first.
    private func reach(_ repo: ResticRepo) async throws {
        try await Repository.attach(repo, client: client, timeout: remoteTimeout)
    }

    /// Nobody is watching an automatic run: leave a trace.
    private func refuse(_ task: BackupTask, trigger: String, now: Date, because reason: String) throws {
        guard trigger != "manuel" else { return }
        var record = RunRecord(
            taskID: task.id, taskName: task.name, trigger: trigger, start: now, status: .failed)
        record.end = now
        record.errors = [reason]
        try journal.write(record)
    }

    /// The disk or the share is no longer there.
    private func vanished(_ destination: Destination, share: URL?) -> Bool {
        switch destination {
        case .disk(let disk): volumes.volume(uuid: disk.volumeUUID) == nil
        case .smb(let smb): share.map { !shares.holds($0, smb) } ?? true
        case .s3: false
        }
    }

    private func resolve(_ task: BackupTask, password: String, s3: S3Keys?, share: URL?) throws -> ResticRepo {
        let repo = try Repository.resolve(
            task.destination, volumes: volumes, password: password, s3: s3, share: share)
        // The task's own repository, and any other one Stelly keeps on the same disk.
        let repositories = [repo.path] + (task.destination.diskUUID.flatMap { volumes.volume(uuid: $0) }
            .map { [$0.url.appending(path: "StellyBackup").path] } ?? [])
        if task.sources.contains(where: { source in repositories.contains { overlaps(source, $0) } }) {
            throw RunError.sourceContainsRepository
        }
        return repo
    }

    /// Once a week, reads back a twelfth of the repository.
    /// False when old versions must not be deleted: check failed or cut short.
    private func verify(_ task: inout BackupTask, repo: ResticRepo, share: URL?,
                        record: inout RunRecord, now: Date) async throws -> Bool {
        let days = isS3(task.destination) ? 30.0 : 7.0
        if let last = task.lastCheck, now.timeIntervalSince(last) < days * 86400 { return !Task.isCancelled }
        let part = (task.checkPart ?? 0) % 12
        let result = try await client.run(checkArguments(task.destination, part: part), repo: repo)
        if result.exitCode == 0 {
            task.lastCheck = now
            task.checkPart = (part + 1) % 12
            return !Task.isCancelled
        }
        if Task.isCancelled || !repositoryReachable(task, repo, share: share) {
            // A vanished disk says nothing about the data: check again next time.
            record.errors.append("Relecture de la sauvegarde interrompue")
        } else if reportsCorruption(result) {
            record.status = .failed
            record.errors.append(corrupted)
            record.errors += errorMessages(result)
        } else {
            record.status = .partial
            record.errors.append(unchecked)
            record.errors += errorMessages(result)
        }
        return false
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
        // Pruning downloads data, which S3 providers bill: less often, and tolerate more waste.
        let days = isS3(task.destination) ? 30.0 : 7.0
        let prune = task.lastPrune.map { now.timeIntervalSince($0) > days * 86400 } ?? true
        var args = ["forget", "--tag", "stelly", "--group-by", "",
                    "--keep-daily", "\(task.retention.daily)",
                    "--keep-weekly", "\(task.retention.weekly)",
                    "--keep-monthly", "\(task.retention.monthly)"]
        if prune { args += isS3(task.destination) ? ["--prune", "--max-unused", "20%"] : ["--prune"] }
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

    private func repositoryReachable(_ task: BackupTask, _ repo: ResticRepo, share: URL?) -> Bool {
        // A remote S3 failure is a failure; only a disk or a share can vanish from under restic.
        if case .s3 = task.destination { return true }
        return !vanished(task.destination, share: share) && FileManager.default.fileExists(atPath: repo.path + "/config")
    }
}

private func isS3(_ destination: Destination) -> Bool {
    if case .s3 = destination { true } else { false }
}

func checkArguments(_ destination: Destination, part: Int) -> [String] {
    if case .s3(let s3) = destination, !s3.readData { return ["check"] }
    return ["check", "--read-data-subset=\(part + 1)/12"]
}

private func explanation(_ error: any Error) -> String {
    switch error {
    case RepoError.unreachable: unreachable
    case RepoError.noBucket: "Le bucket S3 n'existe pas."
    case RepoError.unknownHost: "Adresse du serveur introuvable."
    case RepoError.wrongRegion: "Région S3 incorrecte."
    case RepoError.badCredentials: "Identifiants S3 refusés."
    case RepoError.badShareCredentials: "Identifiants du partage refusés."
    case RepoError.wrongPassword: "Mot de passe de la sauvegarde refusé."
    case RepoError.notARepository: "Sauvegarde introuvable à cette adresse."
    default: "\(error)"
    }
}

private let unreachable = "Le serveur ne répond pas."
private let corrupted = "Données corrompues dans la sauvegarde."
private let unchecked = "Relecture de la sauvegarde impossible."

private func reportsCorruption(_ result: ResticResult) -> Bool {
    let text = (result.lines.map { String(decoding: $0, as: UTF8.self) }.joined(separator: "\n")
        + result.stderr).lowercased()
    return ["ciphertext verification failed", "does not match", "damaged", "integrity"]
        .contains { text.contains($0) }
}

private func refusal(_ error: RunError) -> String {
    switch error {
    case .noPassword: "Mot de passe introuvable dans le trousseau."
    case .sourceContainsRepository: "Un dossier à sauvegarder contient la sauvegarde elle-même."
    case .alreadyRunning: "Une sauvegarde est déjà en cours."
    case .recoveryNotExported: "La fiche de récupération n'a pas été exportée."
    case .keychainLocked: "macOS demande une autorisation pour le mot de passe : ouvrez l'application."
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
        ("operation timed out", unreachable),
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
