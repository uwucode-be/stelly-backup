public func recoverySheet(task: BackupTask, password: String) -> String {
    let path = "/Volumes/\(task.destination.volumeName)/\(task.destination.folder)"
    return """
    FICHE DE RÉCUPÉRATION — Stelly Backup

    À conserver hors de ce Mac. Sans ce mot de passe, les sauvegardes sont perdues.

    Tâche        : \(task.name)
    Disque       : \(task.destination.volumeName) (UUID \(task.destination.volumeUUID))
    Dossier      : \(task.destination.folder)
    Mot de passe : \(password)

    Restaurer sans Stelly Backup (installer restic : brew install restic).
    La commande demande le mot de passe :

    restic -r "\(path)" restore latest --target ~/Restauration

    """
}
