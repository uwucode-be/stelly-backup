public func recoverySheet(task: BackupTask, password: String, accessKey: String? = nil) -> String {
    let location: String
    var access = ""
    let repository: String
    switch task.destination {
    case .disk(let disk):
        location = """
        Disque       : \(disk.volumeName) (UUID \(disk.volumeUUID))
        Dossier      : \(disk.folder)
        """
        repository = "/Volumes/\(disk.volumeName)/\(disk.folder)"
    case .s3(let s3):
        location = """
        Service S3   : \(s3.endpoint)
        Bucket       : \(s3.bucket), dossier \(s3.prefix)
        Région       : \(s3.region ?? "—")
        Clé d'accès  : \(accessKey ?? "—")
        """
        repository = s3.repositoryPath
        access = """
        La clé secrète S3 n'est pas sur cette fiche : reprenez-la (ou créez-en une nouvelle)
        chez votre fournisseur, puis :

        export AWS_ACCESS_KEY_ID="\(accessKey ?? "")"
        export AWS_SECRET_ACCESS_KEY="votre-cle-secrete"

        """
    case .smb(let smb):
        location = "Partage      : //\(smb.host)/\(smb.share), dossier \(smb.folder)"
        access = """
        Ouvrez d'abord le partage : dans le Finder, ⌘K puis
        \(shareURL(smb)?.absoluteString ?? "smb://\(smb.host)/\(smb.share)") (utilisateur \(smb.user)).

        """
        repository = "/Volumes/\(smb.share)/\(smb.folder)"
    }
    return """
    FICHE DE RÉCUPÉRATION — Stelly Backup

    À conserver hors de ce Mac. Sans ce mot de passe, les sauvegardes sont perdues.

    Tâche        : \(task.name)
    \(location)
    Mot de passe : \(password)

    Restaurer sans Stelly Backup (installer restic : brew install restic).
    La commande demande le mot de passe :

    \(access)restic -r "\(repository)" restore latest --target ~/Restauration

    """
}
