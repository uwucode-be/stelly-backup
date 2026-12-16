import StellyCore
import SwiftUI

struct JournalView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Text("Journal").pageTitle()
        List(model.records) { record in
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
            if model.records.isEmpty {
                Text("Aucune sauvegarde pour l'instant.").foregroundStyle(.secondary)
            }
        }
    }
}
