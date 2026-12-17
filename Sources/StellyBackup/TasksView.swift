import AppKit
import StellyCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class TasksScreen: ObservableObject {
    @Published var form: TaskForm?
    @Published var toDelete: BackupTask?
    @Published var automation: AutomationDraft?
}

struct TasksView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var screen: TasksScreen

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if model.tasks.isEmpty {
                empty
            } else {
                Text(model.allBackedUp ? "Tout est sauvegardé" : "Des sauvegardes sont à faire")
                    .pageTitle()
                    .foregroundStyle(model.allBackedUp ? Theme.cyan : Theme.accent)
                ScrollView {
                    VStack(spacing: 12) {
                        ForEach(model.tasks) { card($0) }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .sheet(item: $screen.form) { form in
            TaskFormView(form: form, cancel: { screen.form = nil }) {
                Task {
                    guard let task = await form.save(into: model) else { return }
                    screen.form = nil
                    export(task)
                }
            }
        }
        .sheet(item: $screen.automation) { draft in
            AutomationView(draft: draft, cancel: { screen.automation = nil }) {
                do {
                    try model.update { list in
                        guard let i = list.firstIndex(where: { $0.id == draft.taskID }) else { return }
                        list[i].name = draft.name
                        draft.apply(to: &list[i])
                    }
                } catch {
                    model.message = describe(error)
                }
                screen.automation = nil
            }
        }
        .confirmationDialog(
            "Supprimer « \(screen.toDelete?.name ?? "") » ?",
            isPresented: Binding(get: { screen.toDelete != nil }, set: { if !$0 { screen.toDelete = nil } })
        ) {
            Button("Supprimer la tâche", role: .destructive) {
                let id = screen.toDelete?.id
                do { try model.update { $0.removeAll { $0.id == id } } } catch { model.message = describe(error) }
            }
        } message: {
            Text("Les sauvegardes restent à leur emplacement, et le mot de passe dans le trousseau.")
        }
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Image(nsImage: Theme.picture("mascot"))
                .resizable()
                .scaledToFit()
                .frame(maxHeight: 340)
                .accessibilityHidden(true)
            Text("Rien à sauvegarder pour l'instant").pageTitle()
            Text("Créez une tâche pour protéger vos fichiers.").foregroundStyle(.secondary)
            Button("+ Nouvelle tâche") { screen.form = TaskForm(existing: false, volumes: model.volumes) }
                .buttonStyle(PillButtonStyle(primary: true))
                .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func card(_ task: BackupTask) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(task.name).font(.system(size: 17, weight: .semibold))
            Text("\(task.sources.count) élément(s) → \(task.destination.label)")
                .foregroundStyle(.secondary)
            if let uuid = task.destination.diskUUID { health(uuid) }
            HStack {
                if !task.recoveryExported {
                    Button("Exporter la fiche (obligatoire)") { export(task) }
                        .buttonStyle(PillButtonStyle(primary: true))
                } else {
                    Button(model.running.contains(task.id) ? "En cours…" : "Sauvegarder") {
                        model.backupNow(task)
                    }
                    .buttonStyle(PillButtonStyle(primary: true))
                    .disabled(model.running.contains(task.id) || task.sources.isEmpty)
                    Button("Automatisation…") { screen.automation = AutomationDraft(task) }
                    Button("Fiche…") { export(task) }
                }
                Spacer()
                Button("Supprimer") { screen.toDelete = task }
                    .buttonStyle(PillButtonStyle(color: Theme.danger))
                    .disabled(model.running.contains(task.id))
            }
        }
        .card()
    }

    @ViewBuilder
    private func health(_ uuid: String) -> some View {
        if let report = model.reports[uuid] {
            let speed = report.writeMBps.map { " · \(Int($0)) Mo/s" } ?? ""
            Text("Disque : système de fichiers \(label(report.fileSystem)) · écriture \(label(report.write))\(speed)"
                + " · SMART \(label(report.smart)) · \(Int(report.freeRatio * 100)) % libre"
                + " · \(report.date.formatted(date: .abbreviated, time: .shortened))")
                .font(.caption)
                .foregroundStyle(report.messages.isEmpty ? Color.secondary : Theme.warning)
            ForEach(report.messages, id: \.self) { Text($0).font(.caption).foregroundStyle(Theme.warning) }
        }
        if model.volumes.volume(uuid: uuid) != nil {
            Button("Éjecter en sécurité") { model.eject(uuid) }
                .buttonStyle(.link)
                .disabled(!model.running.isEmpty)
        }
    }

    private func label(_ state: CheckState) -> String {
        switch state {
        case .ok: "correct"
        case .bad: "en défaut"
        case .unavailable: "non disponible"
        }
    }

    private func export(_ task: BackupTask) {
        do {
            guard let password = try model.secrets.get(task.id) else { throw RunError.noPassword }
            let panel = NSSavePanel()
            panel.nameFieldStringValue = "Fiche de récupération — \(task.name).txt"
            panel.allowedContentTypes = [.plainText]
            panel.message = "À conserver hors de ce Mac. Elle contient le mot de passe."
            NSApp.activate(ignoringOtherApps: true)
            guard panel.runModal() == .OK, let url = panel.url else { return }
            var accessKey: String?
            if case .s3 = task.destination { accessKey = try model.s3Secrets.s3Keys(for: task.id)?.accessKey }
            try recoverySheet(task: task, password: password, accessKey: accessKey)
                .write(to: url, atomically: true, encoding: .utf8)
            // The sheet holds the repository password: owner only.
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            try model.update { list in
                guard let i = list.firstIndex(where: { $0.id == task.id }) else { return }
                list[i].recoveryExported = true
            }
        } catch {
            model.message = describe(error)
        }
    }
}
