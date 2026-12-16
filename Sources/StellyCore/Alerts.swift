import Foundation

/// Something worth telling the person.
public struct Notice: Equatable, Sendable {
    public let id: String
    public let title: String
    public let body: String

    public init(id: String, title: String, body: String) {
        (self.id, self.title, self.body) = (id, title, body)
    }
}

public func notices(for event: Coordinator.Event, task: BackupTask?) -> [Notice] {
    let name = task?.name ?? "Sauvegarde"
    switch event {
    case .started:
        return []
    case .finished(let record):
        let outcome: String
        switch record.status {
        case .success, .running: return []
        case .partial: outcome = "sauvegarde partielle"
        case .failed: outcome = "échec de la sauvegarde"
        case .interrupted: outcome = "sauvegarde interrompue"
        }
        return [Notice(id: "run-\(record.taskID.uuidString)", title: "\(record.taskName) : \(outcome)",
                       body: record.errors.first ?? "Détails dans le journal.")]
    case .health(let report):
        guard !report.messages.isEmpty else { return [] }
        return [Notice(id: "health-\(report.volumeUUID)",
                       title: report.canWrite ? "Disque à surveiller" : "Disque en défaut : rien n'y est écrit",
                       body: report.messages.joined(separator: " "))]
    case .refused(let id, _):
        return [Notice(id: "refused-\(id.uuidString)", title: "\(name) : sauvegarde impossible",
                       body: "Ouvrez Stelly Backup pour voir pourquoi.")]
    }
}

/// Tasks without a success for too long; at most one reminder a day each.
/// A task that never succeeded counts from its first attempt.
public func staleNotices(
    _ tasks: [BackupTask], records: [RunRecord], now: Date, alreadySent: [UUID: Date]
) -> [Notice] {
    tasks.compactMap { task in
        let days = task.staleAfterDays ?? 7
        let firstAttempt = records.filter { $0.taskID == task.id }.map(\.start).min()
        guard !task.sources.isEmpty, let since = task.lastSuccess ?? firstAttempt,
              now.timeIntervalSince(since) >= Double(days) * 86400 else { return nil }
        if let sent = alreadySent[task.id], now.timeIntervalSince(sent) < 86400 { return nil }
        return Notice(id: "stale-\(task.id.uuidString)", title: "\(task.name) n'est plus sauvegardée",
                      body: "Aucune sauvegarde réussie depuis \(days) jours.")
    }
}
