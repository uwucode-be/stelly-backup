import StellyCore
import SwiftUI

enum JournalFilter: String, CaseIterable, Identifiable {
    case all = "Tous", success = "Réussies", pending = "En attente", failed = "Échecs"
    var id: String { rawValue }
    func matches(_ status: RunStatus) -> Bool {
        switch self {
        case .all: true
        case .success: status == .success
        case .pending: status == .running
        case .failed: status == .failed || status == .partial || status == .interrupted
        }
    }
}

struct JournalView: View {
    @ObservedObject var model: AppModel

    private var shown: [RunRecord] { model.records.filter { model.journalFilter.matches($0.status) } }
    private var purgeable: Set<UUID> { Set(shown.filter { $0.status != .running }.map(\.id)) }

    var body: some View {
        HStack {
            Text("Journal").pageTitle()
            Spacer()
            Button("Purger", role: .destructive) { model.confirmPurge = true }
                .disabled(purgeable.isEmpty)
        }
        Picker("Filtre", selection: $model.journalFilter) {
            ForEach(JournalFilter.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .confirmationDialog("Supprimer \(purgeable.count) entrée(s) du journal ?",
                            isPresented: $model.confirmPurge, titleVisibility: .visible) {
            Button("Purger", role: .destructive) { model.purgeJournal(purgeable) }
        } message: {
            Text("Les sauvegardes elles-mêmes ne sont pas touchées. Action irréversible.")
        }
        List(shown) { record in
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Déclencheur : \(record.trigger)")
                    Text("Fichiers nouveaux : \(record.filesNew), modifiés : \(record.filesChanged)")
                    Text("Ajouté : \(record.bytesAdded.formatted(.byteCount(style: .file)))")
                    ForEach(Array(record.errors.enumerated()), id: \.offset) { _, error in
                        Text(error).foregroundStyle(Theme.danger).textSelection(.enabled)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } label: {
                HStack {
                    Image(systemName: record.status == .success ? "checkmark.circle" : "exclamationmark.triangle")
                        .foregroundStyle(record.status == .success ? Theme.cyan : Theme.warning)
                    Text(record.taskName)
                    Text(record.status.label)
                    Spacer()
                    Text(record.start.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.secondary)
                }
            }
            .listRowBackground(Color.clear)
        }
        .scrollContentBackground(.hidden)
        .card(padding: 8)
        .overlay {
            if shown.isEmpty {
                Text(model.records.isEmpty ? "Aucune sauvegarde pour l'instant." : "Aucune entrée pour ce filtre.").foregroundStyle(.secondary)
            }
        }
    }
}
