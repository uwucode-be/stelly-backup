import AppKit
import SwiftUI

// No SwiftUI macros (@State, #Preview): they need Xcode. Use ObservableObject.
@main
struct StellyApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @StateObject private var model = AppModel.shared

    var body: some Scene {
        MenuBarExtra {
            MenuView(model: model)
        } label: {
            Image(systemName: model.menuIcon)
        }
        Window("Stelly Backup", id: "main") {
            MainView(model: model)
                .frame(minWidth: 720, minHeight: 480)
        }
    }
}

struct MainView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            if !model.fullDiskAccess {
                HStack {
                    Image(systemName: "lock.shield")
                    Text("Accès complet au disque non accordé : des dossiers protégés seront ignorés.")
                    Spacer()
                    Button("Ouvrir les Réglages") { model.openPrivacySettings() }
                }
                .padding(10)
                .background(.yellow.opacity(0.25))
            }
            if !model.locked.isEmpty {
                HStack {
                    Image(systemName: "key")
                    Text("Sauvegardes automatiques suspendues. Cliquez sur « Autoriser… », "
                        + "puis choisissez « Toujours autoriser » dans la fenêtre de macOS.")
                    Spacer()
                    Button("Autoriser…") { model.authorize() }
                }
                .padding(10)
                .background(.orange.opacity(0.25))
            }
            if model.notificationsRefused {
                Text("Notifications refusées : les problèmes n'apparaîtront qu'ici et sur l'icône.")
                    .padding(6)
            }
            TabView {
                TasksView(model: model).tabItem { Text("Tâches") }
                RestoreView(model: model).tabItem { Text("Restaurer") }
                JournalView(model: model).tabItem { Text("Journal") }
            }
            .padding()
        }
        .onAppear { model.refresh() }
        .alert("Stelly Backup", isPresented: Binding(
            get: { model.message != nil }, set: { if !$0 { model.message = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.message ?? "")
        }
    }
}
