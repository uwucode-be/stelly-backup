import StellyCore
import SwiftUI

struct MenuView: View {
    @ObservedObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(model.allBackedUp ? "Tout est sauvegardé" : "Des sauvegardes sont à faire")
        if !model.locked.isEmpty { Text("Autorisation du trousseau nécessaire : ouvrez l'application") }
        ForEach(model.reports.values.filter { !$0.messages.isEmpty }, id: \.volumeUUID) {
            Text($0.summary)
        }
        Divider()
        ForEach(model.tasks) { task in
            Menu(title(task)) {
                Button("Sauvegarder maintenant") { model.backupNow(task) }
                    .disabled(model.running.contains(task.id) || task.sources.isEmpty)
            }
        }
        Divider()
        Toggle("Lancer à l'ouverture de session", isOn: Binding(
            get: { model.loginEnabled }, set: { model.setLogin($0) }))
        Button("Ouvrir…") {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
        Button("Quitter") { model.quit() }
    }

    private func title(_ task: BackupTask) -> String {
        if model.running.contains(task.id) { return "\(task.name) — en cours…" }
        guard let date = task.lastSuccess else { return "\(task.name) — jamais" }
        return "\(task.name) — \(date.formatted(.relative(presentation: .named)))"
    }
}
