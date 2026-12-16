import StellyCore
import SwiftUI

struct RestoreView: View {
    @ObservedObject var model: AppModel
    @StateObject private var screen = RestoreScreen()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Restaurer").pageTitle()
            HStack {
                Picker("Tâche", selection: Binding(
                    get: { screen.taskID }, set: { screen.selectTask($0, model: model) })
                ) {
                    Text("—").tag(UUID?.none)
                    ForEach(model.tasks) { Text($0.name).tag(Optional($0.id)) }
                }
                .disabled(screen.busy)
                Picker("Version", selection: Binding(
                    get: { screen.snapshot }, set: { screen.show($0, model: model) })
                ) {
                    ForEach(screen.snapshots) {
                        Text($0.time.formatted(date: .abbreviated, time: .shortened)).tag(Optional($0))
                    }
                }
                .disabled(screen.busy)
            }
            HStack {
                Button("Retour") { screen.open(nil, model: model) }.disabled(screen.path.isEmpty || screen.busy)
                Text(screen.path.last ?? "Éléments sauvegardés").lineLimit(1).truncationMode(.middle)
                Spacer()
                if screen.busy { ProgressView().controlSize(.small) }
            }
            List(screen.nodes) { node in
                HStack {
                    Toggle("", isOn: Binding(
                        get: { screen.selection.contains(node.path)
                            || coveringFolder(node.path, in: screen.selection) != nil },
                        set: { on in
                            if on { screen.selection.insert(node.path) } else { screen.selection.remove(node.path) }
                        })
                    )
                    .labelsHidden()
                    .disabled(coveringFolder(node.path, in: screen.selection) != nil)
                    Image(systemName: node.isDirectory ? "folder" : "doc")
                    Text(node.name)
                    if coveringFolder(node.path, in: screen.selection) != nil {
                        Text("inclus par un dossier coché").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if node.isDirectory {
                        Button("Ouvrir") { screen.open(node.path, model: model) }
                            .disabled(screen.busy)
                    } else {
                        Text(node.size.formatted(.byteCount(style: .file))).foregroundStyle(.secondary)
                    }
                }
                .listRowBackground(Color.clear)
            }
            .scrollContentBackground(.hidden)
            .card(padding: 8)
            .overlay {
                if screen.nodes.isEmpty && !screen.busy {
                    Text(screen.taskID == nil ? "Choisissez une tâche pour voir ses fichiers." : "Aucun élément.").foregroundStyle(.secondary)
                }
            }
            // Ticked items stay visible wherever the person browses.
            ForEach(screen.selection.sorted(), id: \.self) { path in
                HStack {
                    Text(path).font(.caption).lineLimit(1).truncationMode(.middle)
                    Button("Retirer") { screen.selection.remove(path) }.buttonStyle(.link)
                }
            }
            HStack {
                Text("\(screen.selection.count) élément(s) sélectionné(s)")
                Spacer()
                Button("Remettre à l'emplacement d'origine…") { screen.confirmOverwrite = true }
                Button("Restaurer dans un dossier…") {
                    let chosen = choosePaths(directories: true, files: false, multiple: false, prompt: "Restaurer ici")
                    if let parent = chosen.first { screen.restore(to: .newFolder(parent: parent), model: model) }
                }
                .buttonStyle(PillButtonStyle(primary: true))
            }
            .disabled(screen.selection.isEmpty || screen.busy)
        }
        .confirmationDialog("Écraser les fichiers actuels ?", isPresented: $screen.confirmOverwrite) {
            Button("Écraser", role: .destructive) { screen.restore(to: .originalLocation, model: model) }
        } message: {
            Text("Les éléments sélectionnés seront remplacés par la version choisie.")
        }
    }
}
