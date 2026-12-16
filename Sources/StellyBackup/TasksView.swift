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
    @StateObject private var screen = TasksScreen()

    var body: some View {
        VStack(alignment: .leading) {
            List(model.tasks) { task in
                HStack {
                    VStack(alignment: .leading) {
                        Text(task.name).font(.headline)
                        Text("\(task.sources.count) élément(s) → \(task.destination.label)")
                            .foregroundStyle(.secondary)
                        if let uuid = task.destination.diskUUID { health(uuid) }
                    }
                    Spacer()
                    if !task.recoveryExported {
                        Button("Exporter la fiche (obligatoire)") { export(task) }
                            .buttonStyle(.borderedProminent)
                    } else {
                        Button("Fiche…") { export(task) }
                        Button("Automatisation…") { screen.automation = AutomationDraft(task) }
                        Button(model.running.contains(task.id) ? "En cours…" : "Sauvegarder") {
                            model.backupNow(task)
                        }
                        .disabled(model.running.contains(task.id) || task.sources.isEmpty)
                    }
                    Button("Supprimer") { screen.toDelete = task }
                        .disabled(model.running.contains(task.id))
                }
            }
            HStack {
                Button("Nouvelle tâche…") { screen.form = TaskForm(existing: false, volumes: model.volumes) }
                Button("Ajouter une sauvegarde existante…") {
                    screen.form = TaskForm(existing: true, volumes: model.volumes)
                }
            }
        }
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

    @ViewBuilder
    private func health(_ uuid: String) -> some View {
        if let report = model.reports[uuid] {
            let speed = report.writeMBps.map { " · \(Int($0)) Mo/s" } ?? ""
            Text("Disque : système de fichiers \(label(report.fileSystem)) · écriture \(label(report.write))\(speed)"
                + " · SMART \(label(report.smart)) · \(Int(report.freeRatio * 100)) % libre"
                + " · \(report.date.formatted(date: .abbreviated, time: .shortened))")
                .font(.caption)
                .foregroundStyle(report.messages.isEmpty ? Color.secondary : Color.orange)
            ForEach(report.messages, id: \.self) { Text($0).font(.caption).foregroundStyle(.orange) }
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
            try model.update { list in
                guard let i = list.firstIndex(where: { $0.id == task.id }) else { return }
                list[i].recoveryExported = true
            }
        } catch {
            model.message = describe(error)
        }
    }
}
