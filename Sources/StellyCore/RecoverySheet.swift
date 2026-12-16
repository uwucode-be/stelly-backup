public func recoverySheet(task: BackupTask, password: String) -> String {
    guard case .disk(let disk) = task.destination else { return "" }
    let path = "/Volumes/\(disk.volumeName)/\(disk.folder)"
    return """
    FICHE DE RÉCUPÉRATION — Stelly Backup

    À conserver hors de ce Mac. Sans ce mot de passe, les sauvegardes sont perdues.

    Tâche        : \(task.name)
    Disque       : \(disk.volumeName) (UUID \(disk.volumeUUID))
    Dossier      : \(disk.folder)
    Mot de passe : \(password)

    Restaurer sans Stelly Backup (installer restic : brew install restic).
    La commande demande le mot de passe :

    restic -r "\(path)" restore latest --target ~/Restauration

    """
}
