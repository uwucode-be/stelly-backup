import AppKit
import StellyCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class TasksScreen: ObservableObject {
    @Published var form: TaskForm?
    @Published var toDelete: BackupTask?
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
                        Text("\(task.sources.count) élément(s) → \(task.destination.volumeName)")
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !task.recoveryExported {
                        Button("Exporter la fiche (obligatoire)") { export(task) }
                            .buttonStyle(.borderedProminent)
                    } else {
                        Button("Fiche…") { export(task) }
                        Button(model.running[task.id] == nil ? "Sauvegarder" : "En cours…") {
                            model.backupNow(task)
                        }
                        .disabled(model.running[task.id] != nil || task.sources.isEmpty)
                    }
                    Button("Supprimer") { screen.toDelete = task }
                        .disabled(model.running[task.id] != nil)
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
        .confirmationDialog(
            "Supprimer « \(screen.toDelete?.name ?? "") » ?",
            isPresented: Binding(get: { screen.toDelete != nil }, set: { if !$0 { screen.toDelete = nil } })
        ) {
            Button("Supprimer la tâche", role: .destructive) {
                let id = screen.toDelete?.id
                do { try model.update { $0.removeAll { $0.id == id } } } catch { model.message = describe(error) }
            }
        } message: {
            Text("Les sauvegardes restent sur le disque, et le mot de passe dans le trousseau.")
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
            try recoverySheet(task: task, password: password).write(to: url, atomically: true, encoding: .utf8)
            try model.update { list in
                guard let i = list.firstIndex(where: { $0.id == task.id }) else { return }
                list[i].recoveryExported = true
            }
        } catch {
            model.message = describe(error)
        }
    }
}
