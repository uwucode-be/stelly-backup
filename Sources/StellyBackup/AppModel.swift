import AppKit
import StellyCore
import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    @Published var tasks: [BackupTask] = []
    @Published var records: [RunRecord] = []
    @Published var running: [UUID: Task<Void, Never>] = [:]
    @Published var message: String?
    @Published var fullDiskAccess = true

    let secrets: any SecretStore = KeychainStore()
    let volumes: any VolumeLocating = SystemVolumes()
    let client: ResticClient
    private let store: ConfigStore
    private let journal: Journal
    private let runner: BackupRunner
    private var configReadable = true

    init() {
        // STELLY_HOME points a development run at throwaway data.
        let home = ProcessInfo.processInfo.environment["STELLY_HOME"].map { URL(filePath: $0) }
            ?? URL.applicationSupportDirectory.appending(path: "Stelly Backup")
        client = ResticClient(binary: Bundle.main.url(forResource: "restic", withExtension: nil)
            ?? URL(filePath: "/opt/homebrew/bin/restic"))
        store = ConfigStore(directory: home)
        journal = Journal(directory: home.appending(path: "journal"))
        runner = BackupRunner(client: client, secrets: secrets, volumes: volumes, journal: journal)
        do {
            tasks = try store.load()
        } catch {
            configReadable = false
            message = "Configuration illisible, rien ne sera écrasé : \(error.localizedDescription)"
        }
        try? journal.recover(now: Date())
        refresh()
    }

    var allBackedUp: Bool { isAllBackedUp(tasks, records: records, now: Date()) }

    var menuIcon: String {
        if !running.isEmpty { return "arrow.triangle.2.circlepath" }
        return allBackedUp ? "externaldrive.badge.checkmark" : "externaldrive.badge.exclamationmark"
    }

    func refresh() {
        records = (try? journal.all()) ?? []
        fullDiskAccess = hasFullDiskAccess()
    }

    /// Changes the task list and writes it; refuses if the existing file could not be read.
    func update(_ change: (inout [BackupTask]) -> Void) throws {
        guard configReadable else { throw CocoaError(.fileReadCorruptFile) }
        var copy = tasks
        change(&copy)
        try store.save(copy)
        tasks = copy
    }

    func backupNow(_ task: BackupTask) {
        guard running[task.id] == nil else { return }
        running[task.id] = Task {
            defer {
                running[task.id] = nil
                refresh()
            }
            do {
                let (record, updated) = try await runner.run(task, trigger: "manuel", now: Date())
                try update { list in
                    guard let i = list.firstIndex(where: { $0.id == task.id }) else { return }
                    list[i].lastSuccess = updated.lastSuccess
                    list[i].lastPrune = updated.lastPrune
                }
                if record.status != .success {
                    let reason = record.errors.first.map { "\n\($0.prefix(300))" } ?? ""
                    message = "\(task.name) : \(record.status.label). Détails dans le journal.\(reason)"
                }
            } catch {
                message = "\(task.name) : \(describe(error))"
            }
        }
        refresh()
    }

    func quit() {
        let alert = NSAlert()
        alert.messageText = "Quitter Stelly Backup ?"
        alert.informativeText = running.isEmpty
            ? "Aucune sauvegarde tant que l'application est fermée."
            : "La sauvegarde en cours sera interrompue."
        alert.addButton(withTitle: "Quitter")
        alert.addButton(withTitle: "Annuler")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        // restic outlives its parent unless it is stopped first.
        let pending = Array(running.values)
        pending.forEach { $0.cancel() }
        Task {
            for task in pending { await task.value }
            NSApp.terminate(nil)
        }
    }

    func openPrivacySettings() {
        let url = "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
        NSWorkspace.shared.open(URL(string: url)!)
    }
}

extension RunStatus {
    var label: String {
        switch self {
        case .running: "en cours"
        case .success: "réussie"
        case .partial: "partielle"
        case .failed: "échec"
        case .interrupted: "interrompue"
        }
    }
}

func describe(_ error: any Error) -> String {
    switch error {
    case RunError.alreadyRunning: "Une sauvegarde est déjà en cours."
    case RunError.recoveryNotExported: "Exportez d'abord la fiche de récupération."
    case RunError.sourceContainsRepository: "Un dossier à sauvegarder contient la sauvegarde elle-même."
    case RunError.noPassword: "Mot de passe introuvable dans le trousseau."
    case RepoError.volumeAbsent: "Le disque n'est pas branché."
    case RepoError.noVolumeUUID:
        "Ce disque n'a pas d'identifiant unique : formatez-le en APFS ou Mac OS étendu."
    case RepoError.wrongPassword: "Mot de passe incorrect."
    case RepoError.notARepository: "Ce dossier n'est pas une sauvegarde."
    case RepoError.restic(let text), RestoreError.restic(let text): "restic : \(text.suffix(400))"
    case RestoreError.emptySelection: "Sélectionnez au moins un élément."
    case let error as SpawnError: error.description
    default: error.localizedDescription
    }
}

/// Panels must be brought forward: the app has no Dock icon.
@MainActor
func choosePaths(directories: Bool, files: Bool, multiple: Bool, prompt: String) -> [URL] {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = directories
    panel.canChooseFiles = files
    panel.allowsMultipleSelection = multiple
    panel.canCreateDirectories = directories
    panel.prompt = prompt
    NSApp.activate(ignoringOtherApps: true)
    return panel.runModal() == .OK ? panel.urls : []
}
