import AppKit
import StellyCore
import SwiftUI

/// State of the "new task" / "existing backup" sheet.
@MainActor
final class TaskForm: ObservableObject, Identifiable {
    let existing: Bool
    @Published var name = ""
    @Published var sources: [String] = []
    @Published var excludes = ".Trash\n.DS_Store\nLibrary/Caches"
    @Published var volumeUUID = ""
    @Published var repositoryFolder: URL?
    @Published var retention = Retention()
    let automation = AutomationDraft()
    enum Kind: Hashable { case disk, s3 }
    @Published var kind = Kind.disk { didSet { automation.isDisk = kind == .disk } }
    @Published var endpoint = ""
    @Published var bucket = ""
    @Published var prefix = ""
    @Published var region = ""
    @Published var accessKey = ""
    @Published var secretKey = ""
    @Published var readData = false
    @Published var connection: String?
    @Published var password: String
    @Published var busy = false
    @Published var error: String?
    let disks: [Volume]
    let unusableDisks = SystemVolumes().unusableDiskNames()

    init(existing: Bool, volumes: any VolumeLocating) {
        self.existing = existing
        password = existing ? "" : generatePassword()
        disks = volumes.mounted().filter {
            (try? $0.url.resourceValues(forKeys: [.volumeIsInternalKey]))?.volumeIsInternal == false
        }
        volumeUUID = disks.first?.uuid ?? ""
    }

    var isValid: Bool {
        guard !name.isEmpty, !password.isEmpty, existing || !sources.isEmpty else { return false }
        if kind == .s3 { return s3Complete }
        return existing ? repositoryFolder != nil : !volumeUUID.isEmpty
    }

    var s3Complete: Bool {
        (endpoint.hasPrefix("https://") || endpoint.hasPrefix("http://"))
            && !bucket.isEmpty && !accessKey.isEmpty && !secretKey.isEmpty
    }

    private var keys: S3Keys? { kind == .s3 ? S3Keys(accessKey: accessKey, secretKey: secretKey) : nil }

    /// A new folder per task, inside the one the person chose.
    private func s3Destination(id: UUID) -> Destination {
        let folder = existing ? prefix : [prefix, id.uuidString].filter { !$0.isEmpty }.joined(separator: "/")
        return .s3(S3Destination(
            endpoint: endpoint.trimmingCharacters(in: .whitespaces), bucket: bucket, prefix: folder,
            region: region.isEmpty ? nil : region, readData: readData))
    }

    func testConnection() async {
        busy = true
        defer { busy = false }
        connection = "Connexion…"
        do {
            let repo = try Repository.resolve(
                s3Destination(id: UUID()), volumes: SystemVolumes(),
                password: password.isEmpty ? "test" : password, s3: keys)
            try await Repository.attach(repo, client: AppModel.shared.client)
            connection = connectionMessage(for: nil, existing: existing)
        } catch {
            connection = (error as? RepoError).flatMap { connectionMessage(for: $0, existing: existing) }
                ?? describe(error)
        }
    }

    func save(into model: AppModel) async -> BackupTask? {
        busy = true
        defer { busy = false }
        do {
            let id = UUID()
            let destination = kind == .s3 ? s3Destination(id: id) : try makeDestination(id: id)
            guard !isUsed(destination, by: model.tasks) else { throw RepoError.alreadyUsed }
            let repo = try Repository.resolve(
                destination, volumes: model.volumes, password: password, s3: keys)
            if existing {
                try await Repository.attach(repo, client: model.client)
            } else {
                try await Repository.create(repo, client: model.client)
            }
            // Stored before the task exists, and never deleted: losing it loses the backups.
            try model.secrets.set(password, for: id)
            if let keys { try model.s3Secrets.setS3Keys(keys, for: id) }
            var task = BackupTask(
                id: id, name: name, sources: sources,
                excludes: excludes.split(separator: "\n").map(String.init),
                destination: destination, retention: retention)
            automation.apply(to: &task)
            try model.update { $0.append(task) }
            return task
        } catch {
            self.error = describe(error)
            return nil
        }
    }

    private func makeDestination(id: UUID) throws -> Destination {
        if let folder = repositoryFolder, existing {
            let values = try folder.resourceValues(forKeys: [.volumeURLKey, .volumeUUIDStringKey])
            guard let uuid = values.volumeUUIDString, let root = values.volume else {
                throw RepoError.noVolumeUUID
            }
            let relative = folder.path.dropFirst(root.path.count).drop { $0 == "/" }
            let volume = disks.first { $0.uuid == uuid }
            return .disk(DiskDestination(
                volumeUUID: uuid, volumeName: volume?.name ?? root.lastPathComponent,
                folder: String(relative)))
        }
        guard let disk = disks.first(where: { $0.uuid == volumeUUID }) else { throw RepoError.volumeAbsent }
        return .disk(DiskDestination(
            volumeUUID: disk.uuid, volumeName: disk.name, folder: "StellyBackup/\(id.uuidString)"))
    }
}

struct TaskFormView: View {
    @ObservedObject var form: TaskForm
    let cancel: () -> Void
    let submit: () -> Void

    var body: some View {
        Form {
            TextField("Nom", text: $form.name)
            LabeledContent("À sauvegarder") {
                VStack(alignment: .leading) {
                    ForEach(form.sources, id: \.self) { path in
                        HStack {
                            Text(path).lineLimit(1).truncationMode(.middle)
                            Button("Retirer") { form.sources.removeAll { $0 == path } }
                        }
                    }
                    Button("Ajouter…") {
                        let urls = choosePaths(directories: true, files: true, multiple: true, prompt: "Ajouter")
                        form.sources += urls.map(\.path).filter { !form.sources.contains($0) }
                    }
                }
            }
            LabeledContent("Exclusions (une par ligne)") {
                TextEditor(text: $form.excludes).frame(height: 60).font(.body.monospaced())
            }
            Picker("Destination", selection: $form.kind) {
                Text("Disque externe").tag(TaskForm.Kind.disk)
                Text("Stockage S3").tag(TaskForm.Kind.s3)
            }
            if form.kind == .s3 {
                S3Fields(form: form)
            } else if form.existing {
                LabeledContent("Dossier de la sauvegarde") {
                    HStack {
                        Text(form.repositoryFolder?.path ?? "—").lineLimit(1).truncationMode(.middle)
                        Button("Choisir…") {
                            form.repositoryFolder = choosePaths(
                                directories: true, files: false, multiple: false, prompt: "Choisir").first
                        }
                    }
                }
            } else if form.disks.isEmpty {
                Text("Aucun disque externe utilisable n'est branché.").foregroundStyle(.red)
            } else {
                Picker("Disque", selection: $form.volumeUUID) {
                    ForEach(form.disks, id: \.uuid) { Text($0.name).tag($0.uuid) }
                }
            }
            if form.kind == .disk, !form.existing, !form.unusableDisks.isEmpty {
                Text("Disques refusés, sans identifiant unique : \(form.unusableDisks.joined(separator: ", ")). "
                    + "Formatez-les en APFS ou Mac OS étendu.")
                    .foregroundStyle(.orange)
            }
            Stepper("Versions quotidiennes : \(form.retention.daily)", value: $form.retention.daily, in: 1...60)
            Stepper("Hebdomadaires : \(form.retention.weekly)", value: $form.retention.weekly, in: 0...52)
            Stepper("Mensuelles : \(form.retention.monthly)", value: $form.retention.monthly, in: 0...120)
            AutomationFields(draft: form.automation)
            TextField("Mot de passe", text: $form.password).font(.body.monospaced())
            if let error = form.error { Text(error).foregroundStyle(.red) }
            HStack {
                if form.busy { ProgressView().controlSize(.small) }
                Spacer()
                Button("Annuler", action: cancel)
                Button(form.existing ? "Ouvrir" : "Créer", action: submit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!form.isValid || form.busy)
            }
        }
        .padding()
        .frame(width: 560)
    }
}
