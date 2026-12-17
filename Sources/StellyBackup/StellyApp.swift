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
                .frame(minWidth: 860, minHeight: 540)
        }
        .windowStyle(.hiddenTitleBar)
        Window("Manuel d'utilisation", id: "manual") {
            ManualView().frame(minWidth: 520, minHeight: 480)
        }
        .defaultSize(width: 760, height: 700)
        .commands { HelpCommands() }
    }
}

struct HelpCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .help) {
            Button("Manuel d'utilisation") {
                openWindow(id: "manual")
                NSApp.activate(ignoringOtherApps: true)
            }
            .keyboardShortcut("?", modifiers: .command)
        }
    }
}

enum Page: String, CaseIterable {
    case tasks = "Tâches"
    case restore = "Restaurer"
    case journal = "Journal"
}

@MainActor
final class Navigation: ObservableObject {
    @Published var page = Page.tasks
}

struct MainView: View {
    @ObservedObject var model: AppModel
    @StateObject private var navigation = Navigation()
    @StateObject private var tasks = TasksScreen()

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Theme.border.frame(width: 1)
            VStack(alignment: .leading, spacing: 12) {
                notices
                switch navigation.page {
                case .tasks: TasksView(model: model, screen: tasks)
                case .restore: RestoreView(model: model)
                case .journal: JournalView(model: model)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .themed()
        .onAppear { model.refresh() }
        .alert("Stelly Backup", isPresented: Binding(
            get: { model.message != nil }, set: { if !$0 { model.message = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.message ?? "")
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Image(nsImage: Theme.picture("avatar"))
                    .resizable()
                    .scaledToFill()
                    .scaleEffect(1.2)
                    .frame(width: 40, height: 40)
                    .clipShape(.circle)
                    .accessibilityHidden(true)
                Text("Stelly").font(.system(size: 17, weight: .semibold))
            }
            .padding(.bottom, 20)
            ForEach(Page.allCases, id: \.self) { page in
                let active = navigation.page == page
                Button {
                    navigation.page = page
                } label: {
                    HStack(spacing: 8) {
                        if active { Circle().fill(Theme.accent).frame(width: 6, height: 6) }
                        Text(page.rawValue).font(.system(size: 13, weight: .medium))
                    }
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(active ? Theme.card : .clear, in: .rect(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(active ? Theme.accent : .clear))
                    .foregroundStyle(active ? .primary : .secondary)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .accessibilityAddTraits(active ? .isSelected : [])
            }
            Button {
                navigation.page = .tasks
                tasks.form = TaskForm(existing: false, volumes: model.volumes)
            } label: {
                Text("+ Nouvelle tâche").frame(maxWidth: .infinity)
            }
            .buttonStyle(PillButtonStyle(primary: true))
            .padding(.top, 16)
            Spacer()
            Button {
                navigation.page = .tasks
                tasks.form = TaskForm(existing: true, volumes: model.volumes)
            } label: {
                Text("Sauvegarde existante…").frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 14).padding(.bottom, 16)
        // Room for the window buttons: the title bar is hidden.
        .padding(.top, 20)
        .frame(width: 212)
    }

    @ViewBuilder
    private var notices: some View {
        if !model.fullDiskAccess {
            HStack {
                Image(systemName: "lock.shield")
                Text("Accès complet au disque non accordé : des dossiers protégés seront ignorés.")
                Spacer()
                Button("Ouvrir les Réglages") { model.openPrivacySettings() }
            }
            .notice(Theme.accent)
        }
        if !model.locked.isEmpty {
            HStack {
                Image(systemName: "key")
                Text("Sauvegardes automatiques suspendues. Cliquez sur « Autoriser… », "
                    + "puis choisissez « Toujours autoriser » dans la fenêtre de macOS.")
                Spacer()
                Button("Autoriser…") { model.authorize() }
            }
            .notice(Theme.warning)
        }
        if model.notificationsRefused {
            Text("Notifications refusées : les problèmes n'apparaîtront qu'ici et sur l'icône.")
                .frame(maxWidth: .infinity, alignment: .leading)
                .notice(Theme.cyan)
        }
    }
}
