# Essai restic sur partage SMB — 2026-12-16

Partage d'un NAS Synology, monté par le Finder, Mac en Wi-Fi. restic 0.20.0, seul.

| Étape | Résultat |
|---|---|
| `init` | OK (13 s) |
| 3 `backup` de 1 Gio | OK, 40 à 45 s chacun |
| `check --read-data` | aucune erreur (146 s) |
| `forget --prune` puis `check` | OK |
| Wi-Fi coupé pendant un `backup` de 2 Gio | un envoi réessayé (`device not configured`), sauvegarde terminée (186 s) |
| `unlock`, `backup`, `check` | OK ; 1 verrou retiré, 8 fichiers en double signalés comme non critiques |

`GODEBUG=asyncpreemptoff=1` non nécessaire.

**Décision : SMB retenu** (tâche 5), pas de repli vers SFTP.
