import StellyCore
import SwiftUI

struct MenuView: View {
    @ObservedObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(model.allBackedUp ? "Tout est sauvegardé" : "Des sauvegardes sont à faire")
        Divider()
        ForEach(model.tasks) { task in
            Menu(title(task)) {
                Button("Sauvegarder maintenant") { model.backupNow(task) }
                    .disabled(model.running[task.id] != nil || task.sources.isEmpty)
            }
        }
        Divider()
        Button("Ouvrir…") {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
        Button("Quitter") { model.quit() }
    }

    private func title(_ task: BackupTask) -> String {
        if model.running[task.id] != nil { return "\(task.name) — en cours…" }
        guard let date = task.lastSuccess else { return "\(task.name) — jamais" }
        return "\(task.name) — \(date.formatted(.relative(presentation: .named)))"
    }
}
