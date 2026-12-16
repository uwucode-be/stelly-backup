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
        guard !name.isEmpty, !password.isEmpty else { return false }
        return existing ? repositoryFolder != nil : !sources.isEmpty && !volumeUUID.isEmpty
    }

    func save(into model: AppModel) async -> BackupTask? {
        busy = true
        defer { busy = false }
        do {
            let id = UUID()
            let destination = try makeDestination(id: id)
            let repo = try Repository.resolve(destination, volumes: model.volumes, password: password)
            if existing {
                try await Repository.attach(repo, client: model.client)
            } else {
                try await Repository.create(repo, client: model.client)
            }
            // Stored before the task exists, and never deleted: losing it loses the backups.
            try model.secrets.set(password, for: id)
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
            if form.existing {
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
            if !form.existing, !form.unusableDisks.isEmpty {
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
