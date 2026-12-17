import AppKit
import StellyCore
import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published var tasks: [BackupTask] = []
    @Published var records: [RunRecord] = []
    @Published var journalFilter = JournalFilter.all
    @Published var confirmPurge = false
    @Published var running: Set<UUID> = []
    @Published var reports: [String: HealthReport] = [:]
    /// Tasks whose password macOS will only hand over after asking the person.
    @Published var locked: [UUID] = []
    @Published var notificationsRefused = false
    @Published var loginEnabled = LoginAgent.isEnabled
    @Published var message: String?
    @Published var fullDiskAccess = true

    let secrets = KeychainStore()
    let s3Secrets = KeychainStore(service: "local.stelly.backup.s3")
    let smbSecrets = KeychainStore(service: "local.stelly.backup.smb")
    let volumes = SystemVolumes()
    let client: ResticClient
    private let store: ConfigStore
    private let journal: Journal
    private let healthStore: HealthStore
    private let coordinator: Coordinator
    private let notifier = Notifier()
    private var configReadable = true

    private init() {
        // A second copy would mark the first one's running backup as interrupted.
        if let id = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id)
               .contains(where: { $0 != .current }) {
            exit(0)
        }
        // STELLY_HOME points a development run at throwaway data.
        let home = ProcessInfo.processInfo.environment["STELLY_HOME"].map { URL(filePath: $0) }
            ?? URL.applicationSupportDirectory.appending(path: "Stelly Backup")
        // Only the bundled restic is trusted: it receives the repository password and S3 keys.
        // Debug builds (swift run) have no bundle, so they may use Homebrew's.
        #if DEBUG
        let fallback = URL(filePath: "/opt/homebrew/bin/restic")
        #else
        let fallback = Bundle.main.bundleURL.appending(path: "Contents/Resources/restic")
        #endif
        client = ResticClient(binary: Bundle.main.url(forResource: "restic", withExtension: nil) ?? fallback)
        store = ConfigStore(directory: home)
        journal = Journal(directory: home.appending(path: "journal"))
        healthStore = HealthStore(directory: home.appending(path: "health"))
        let runner = BackupRunner(
            client: client, secrets: secrets, volumes: volumes, journal: journal, s3Secrets: s3Secrets,
            smbSecrets: smbSecrets)
        coordinator = Coordinator(
            runner: runner, store: store, journal: journal, healthStore: healthStore, volumes: volumes,
            health: { await DiskHealth().check($0, now: $1) })
        do {
            tasks = try store.load()
        } catch {
            configReadable = false
            message = "Configuration illisible, rien ne sera écrasé : \(error.localizedDescription)"
        }
        try? journal.recover(now: Date())
        for uuid in Set(tasks.compactMap(\.destination.diskUUID)) { reports[uuid] = healthStore.latest(uuid) }
        refresh()
    }

    var allBackedUp: Bool {
        isAllBackedUp(tasks, records: records, reports: Array(reports.values), now: Date())
    }

    var menuIcon: String {
        if !running.isEmpty { return "arrow.triangle.2.circlepath" }
        return allBackedUp && locked.isEmpty
            ? "externaldrive.badge.checkmark" : "externaldrive.badge.exclamationmark"
    }

    func start() {
        Task {
            for await event in coordinator.events { handle(event) }
        }
        Task { notificationsRefused = await !notifier.authorize() }
        Task {
            do {
                try await LoginAgent.repair()
            } catch {
                message = "Lancement à l'ouverture de session à réactiver : \(describe(error))"
                notifier.post(Notice(id: "login", title: "Stelly Backup", body: message ?? ""))
            }
            loginEnabled = LoginAgent.isEnabled
        }
        locked = tasks.filter { task in
            secrets.needsAuthorization(task.id)
                || remoteStore(task)?.needsAuthorization(task.id) == true
        }.map(\.id)
        if !locked.isEmpty {
            notifier.post(Notice(
                id: "keychain", title: "Stelly Backup attend votre autorisation",
                body: "Ouvrez l'application : les sauvegardes automatiques sont suspendues."))
        }
        volumesChanged()
    }

    /// Lets macOS show its password window, at a moment the person chose.
    func authorize() {
        var still = stillLocked(locked, secrets: secrets)
        for task in tasks where locked.contains(task.id) {
            if let store = remoteStore(task) { still += stillLocked([task.id], secrets: store) }
        }
        locked = Array(Set(still))
        volumesChanged()
    }

    func volumesChanged() {
        guard locked.isEmpty else { return }
        Task { await coordinator.volumesChanged(now: Date()) }
        objectWillChange.send()
    }

    func tick() {
        remindStale()
        guard locked.isEmpty else { return }
        Task { await coordinator.tick(now: Date()) }
    }

    func stop() async { await coordinator.stopAll() }

    func refresh() {
        records = (try? journal.all()) ?? []
        if configReadable { tasks = (try? store.load()) ?? tasks }
        fullDiskAccess = hasFullDiskAccess()
        loginEnabled = LoginAgent.isEnabled
    }

    func purgeJournal(_ ids: Set<UUID>) {
        try? journal.remove(ids: ids)
        refresh()
    }

    /// Changes the task list and writes it; refuses if the existing file could not be read.
    func update(_ change: (inout [BackupTask]) -> Void) throws {
        guard configReadable else { throw CocoaError(.fileReadCorruptFile) }
        tasks = try store.update(change)
    }

    /// Where the second secret of a task lives, if its destination needs one.
    private func remoteStore(_ task: BackupTask) -> KeychainStore? {
        switch task.destination {
        case .disk: nil
        case .s3: s3Secrets
        case .smb: smbSecrets
        }
    }

    /// The repository of a task, with what is needed to open it; mounts its share.
    func repository(for task: BackupTask) async throws -> ResticRepo {
        guard let password = try secrets.get(task.id) else { throw RunError.noPassword }
        var keys: S3Keys?
        var smbPassword: String?
        if case .s3 = task.destination { keys = try s3Secrets.s3Keys(for: task.id) }
        if case .smb = task.destination { smbPassword = try smbSecrets.get(task.id) }
        return try await Repository.open(
            task.destination, volumes: volumes, password: password, s3: keys, smbPassword: smbPassword)
    }

    func backupNow(_ task: BackupTask) {
        guard !running.contains(task.id) else { return }
        running.insert(task.id)
        Task {
            do {
                try await coordinator.backupNow(task.id, now: Date())
            } catch {
                message = "\(task.name) : \(describe(error))"
            }
            running.remove(task.id)
            refresh()
        }
    }

    func setLogin(_ enabled: Bool) {
        do { try LoginAgent.set(enabled) } catch { message = describe(error) }
        loginEnabled = LoginAgent.isEnabled
    }

    func eject(_ uuid: String) {
        guard let volume = volumes.volume(uuid: uuid) else { return }
        do { try NSWorkspace.shared.unmountAndEjectDevice(at: volume.url) } catch { message = describe(error) }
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
        if alert.runModal() == .alertFirstButtonReturn { NSApp.terminate(nil) }
    }

    func openPrivacySettings() {
        let url = "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
        NSWorkspace.shared.open(URL(string: url)!)
    }

    private func handle(_ event: Coordinator.Event) {
        var taskID: UUID?
        switch event {
        case .started(let id):
            running.insert(id)
            taskID = id
        case .finished(let record):
            running.remove(record.taskID)
            taskID = record.taskID
        case .health(let report):
            reports[report.volumeUUID] = report
        case .refused(let id, let error):
            if error as? RunError == .keychainLocked, !locked.contains(id) { locked.append(id) }
            running.remove(id)
            taskID = id
        }
        refresh()
        for notice in notices(for: event, task: tasks.first { $0.id == taskID }) { notifier.post(notice) }
    }

    private func remindStale() {
        let key = "staleRemindersSent"
        var sent = UserDefaults.standard.dictionary(forKey: key) as? [String: Date] ?? [:]
        let previous = Dictionary(uniqueKeysWithValues: sent.compactMap { id, date in
            UUID(uuidString: id).map { ($0, date) }
        })
        for notice in staleNotices(tasks, records: records, now: Date(), alreadySent: previous) {
            notifier.post(notice)
            sent[String(notice.id.dropFirst("stale-".count))] = Date()
        }
        UserDefaults.standard.set(sent, forKey: key)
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
    case RunError.keychainLocked: "macOS demande une autorisation pour le mot de passe."
    case CoordinatorError.unhealthyDisk: "Le disque est en défaut : rien n'y est écrit."
    case CoordinatorError.unknownTask: "Cette tâche n'existe plus."
    case CoordinatorError.stopped: "L'application se ferme."
    case RepoError.volumeAbsent: "Le disque n'est pas branché."
    case RepoError.noVolumeUUID:
        "Ce disque n'a pas d'identifiant unique : formatez-le en APFS ou Mac OS étendu."
    case RepoError.wrongPassword: "Mot de passe incorrect."
    case RepoError.notARepository: "Ce dossier n'est pas une sauvegarde."
    case RepoError.restic(let text), RestoreError.restic(let text): "restic : \(text.suffix(400))"
    case RepoError.unreachable: "Le serveur ne répond pas : vérifiez l'adresse et le réseau."
    case RepoError.badCredentials: "Identifiants S3 refusés : vérifiez la clé d'accès et la clé secrète."
    case RepoError.noBucket: "Ce bucket n'existe pas : vérifiez son nom."
    case RepoError.unknownHost: "Serveur introuvable : vérifiez l'adresse."
    case RepoError.wrongRegion: "Région incorrecte pour ce bucket."
    case RepoError.alreadyUsed: "Une autre tâche utilise déjà cette sauvegarde."
    case RepoError.unsupported: "Ce type de destination n'est pas encore pris en charge."
    case RepoError.badFolder: "Le dossier ne peut pas contenir « .. »."
    case RepoError.badShareCredentials:
        "Le partage refuse la connexion : vérifiez l'utilisateur et le mot de passe."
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
