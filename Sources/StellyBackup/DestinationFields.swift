import StellyCore
import SwiftUI

/// S3 settings of the "new task" / "existing backup" sheet.
struct S3Fields: View {
    @ObservedObject var form: TaskForm

    var body: some View {
        TextField("Adresse du service", text: $form.endpoint, prompt: Text("https://s3.eu-west-3.amazonaws.com"))
        TextField("Bucket", text: $form.bucket)
        TextField(form.existing ? "Dossier de la sauvegarde" : "Dossier (facultatif)", text: $form.prefix)
        TextField("Région (facultative)", text: $form.region)
        TextField("Clé d'accès", text: $form.accessKey).font(.body.monospaced())
        SecureField("Clé secrète", text: $form.secretKey)
        Toggle("Relire les données chaque mois (téléchargements facturés)", isOn: $form.readData)
        HStack {
            Button("Tester la connexion") { Task { await form.testConnection() } }
                .disabled(!form.s3Complete || form.busy)
            if let result = form.connection { Text(result).foregroundStyle(.secondary) }
        }
    }
}

/// Network share settings of the same sheet.
struct SMBFields: View {
    @ObservedObject var form: TaskForm

    var body: some View {
        TextField("Serveur", text: $form.host, prompt: Text("nas.local"))
        TextField("Partage", text: $form.share)
        TextField("Utilisateur", text: $form.user)
        SecureField("Mot de passe du partage", text: $form.sharePassword)
        TextField(form.existing ? "Dossier de la sauvegarde" : "Dossier (facultatif)", text: $form.shareFolder)
        HStack {
            Button("Tester la connexion") { Task { await form.testConnection() } }
                .disabled(!form.smbComplete || form.busy)
            if let result = form.connection { Text(result).foregroundStyle(.secondary) }
        }
    }
}
