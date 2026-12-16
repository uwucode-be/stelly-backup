# Stelly Backup — Livraison 3 (S3 et partage réseau) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Sauvegarder et restaurer vers un stockage S3 (AWS et compatibles) et vers un partage SMB, avec le même chiffrement, planning, journal et alertes.

**Architecture:** La destination devient un type à trois cas. Un seul endroit (`Repository.resolve`) la traduit en dépôt restic et en variables d'environnement ; le reste du code ne distingue que « disque » (santé, branchement) du reste. S3 d'abord (tâches 1 à 3), SMB ensuite (4 et 5) : chaque moitié est utilisable seule.

**Tech Stack:** comme avant, plus le dépôt S3 de restic et `NetFS`. Serveur S3 local de test : MinIO (sinon `rclone serve s3`).

**Spec:** `docs/superpowers/specs/2026-12-16-stelly-backup-design.md`

## Global Constraints

- Celles des plans 1 et 2 restent valables (français, sans macros SwiftUI, pas de `Process`, fichiers < 500 lignes, commits sans `Co-Authored-By`, compiler avec `scripts/swift.sh`).
- Clés S3 et mot de passe SMB : trousseau uniquement. Jamais en argument, dans `tasks.json` ou au journal (à expurger comme le mot de passe du dépôt).
- Un `tasks.json` des livraisons 1 et 2 se charge tel quel, et une tâche « disque » s'écrit dans le même format qu'avant.
- Pas de contrôle matériel ni de déclenchement au branchement hors disque.
- Relecture S3 : `restic check` mensuel **sans** téléchargement des données ; relecture de 1/12 activable par tâche. SMB : comme le disque.
- Nettoyage S3 : `prune` au plus une fois par mois, `--max-unused 20%`, pour limiter les téléchargements facturés **(choix Claude)**.
- Jamais de rétention après une sauvegarde partielle ou une relecture non réussie.
- Destination injoignable : partage SMB → en attente, sans entrée au journal (comme un disque absent) ; S3 → échec journalisé, avec l'espacement existant (1 h, puis 1 jour).
- Ne jamais écrire dans un dossier qui n'est pas le partage attendu réellement monté.

## Review Focus

1. `tasks.json` des livraisons précédentes (tâche 1).
2. Clés ou adresse S3 erronées à la création : message clair en moins de 60 s, aucune tâche à moitié créée (tâche 2).
3. Réseau coupé en plein envoi : jamais « réussie » ; l'exécution suivante passe sans verrou bloquant (tâche 3).
4. Nom de partage avec espaces ou accents, mot de passe avec `@ : /` (tâche 5).
5. Dossier résiduel ou autre partage monté au même nom sous `/Volumes` : rien n'est écrit (tâche 5).

## Fichiers

```
Sources/StellyCore/   Destination (nouveau), S3, SMBMount (nouveau) ; Repository, BackupRunner,
                      Coordinator, Status, RecoverySheet, Secrets modifiés
Sources/StellyBackup/ DestinationFields (nouveau) ; TaskForm, TasksView, AppModel modifiés
```

---

### Task 1: Type de destination

**Files:** Create `Sources/StellyCore/Destination.swift` ; Modify tous les usages de `task.destination` ; Test `DestinationTests.swift`

**Interfaces — Produces:**
```swift
struct SMBDestination: Codable, Equatable, Sendable { var host, share, user, folder: String }
struct S3Destination: Codable, Equatable, Sendable { var endpoint, bucket, prefix: String; var region: String?; var readData: Bool }
enum Destination: Codable, Equatable, Sendable { case disk(DiskDestination), smb(SMBDestination), s3(S3Destination)
  var diskUUID: String? ; var label: String }   // label : nom du disque, "hôte/partage", ou "bucket"
// BackupTask.destination: Destination
```
Format JSON : disque à plat (ancien format) ; `{"smb":{…}}`, `{"s3":{…}}`.

- [ ] **Step 1:** branche `livraison-3`, commit de ce plan.
- [ ] **Step 2: Tests :** `oldDiskTaskDecodesAsDisk` (JSON de la livraison 2 en dur) ; `diskTaskKeepsTheOldShape` ; `s3AndSMBRoundTrip`.
- [ ] **Step 3:** implémenter ; `Coordinator`, `Status`, `AppModel` passent par `diskUUID`.
- [ ] **Step 4:** `scripts/swift.sh test` → tout passe. Commit `refactor: destination types`.

### Task 2: Dépôt S3

**Files:** Create `Sources/StellyCore/S3.swift` ; Modify `ResticClient.swift`, `Repository.swift`, `Secrets.swift` ; Test `S3Tests.swift`, `Support.swift`

**Interfaces — Produces:**
```swift
// ResticRepo : var environment: [String: String] = [:]
struct S3Keys: Codable, Equatable, Sendable { var accessKey, secretKey: String }
struct KeychainStore { init(service: String = "local.stelly.backup") }   // "….s3", "….smb"
struct Credentials: Sendable { let password: String; var s3: S3Keys?; var smbPassword: String? }
static func Repository.resolve(_ d: Destination, volumes:, shares:, credentials: Credentials) async throws -> ResticRepo
// RepoError : + unreachable, badCredentials
// Support.swift : struct LocalS3 { init() throws; let endpoint: String; let keys: S3Keys; func stop() }
```
Dépôt : `s3:<endpoint>/<bucket>/<prefix>` ; environnement `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_DEFAULT_REGION` si région. `create`/`attach` : abandon après 60 s → `.unreachable` ; `AccessDenied`, `InvalidAccessKeyId`, `SignatureDoesNotMatch` → `.badCredentials`.

- [ ] **Step 1:** installer MinIO (`brew install minio`, téléchargement : accord de l'utilisateur requis). Les tests S3 sont ignorés avec un message si le binaire manque.
- [ ] **Step 2: Tests :** `createBackupRestoreRoundTrip` (octets identiques) ; `wrongKeysAreBadCredentials` ; `unknownHostIsUnreachableWithinAMinute` ; `secretKeyNeverInArgumentsOrErrors`.
- [ ] **Step 3:** échec, implémenter, passe. Commit `feat: s3 repository`.

### Task 3: S3 dans l'exécution

**Files:** Modify `BackupRunner.swift`, `Coordinator.swift`, `RecoverySheet.swift` ; Test `BackupRunnerTests.swift`, `CoordinatorTests.swift`

**Interfaces — Consumes:** tâches 1 et 2. `BackupRunner.init(..., s3Secrets: SecretStore, smbSecrets: SecretStore, shares:)` ; les identifiants sont lus avec la même règle `needsAuthorization` que le mot de passe.

- [ ] **Step 1: Tests :** `s3TaskRunsOnScheduleWithoutHealthCheck` ; `s3CheckIsMonthlyAndReadsNoData` ; `s3PruneIsMonthly` ; `serverStoppedMidUploadIsNotSuccessAndNextRunSucceeds` ; `unreachableS3IsJournalledOnceThenBacksOff` ; `recoverySheetGivesTheS3Command` (contient `restic -r "s3:…"` et l'identifiant de clé, **pas** la clé secrète).
- [ ] **Step 2:** échec, implémenter, passe. La fiche indique que les clés S3 se retrouvent chez le fournisseur. Commit `feat: s3 backups`.

### Task 4: SMB, essai réel avant de s'engager

**Files:** Create `docs/essai-smb.md`

- [ ] **Step 1:** demander à l'utilisateur un partage SMB réel (NAS) et un dossier vide ; il le monte lui-même dans le Finder. Aucun réglage de partage du Mac n'est modifié sans son accord.
- [ ] **Step 2:** avec restic seul : `init`, trois `backup` d'environ 1 Go, `check --read-data`, `forget --prune`, puis une coupure réseau pendant un `backup`, `unlock`, nouveau `backup`. Refaire avec `GODEBUG=asyncpreemptoff=1` en cas d'erreur.
- [ ] **Step 3:** noter résultats et décision dans `docs/essai-smb.md`. Réussi → tâche 5. Échec → **s'arrêter** et proposer SFTP à la place (repli prévu par la spec). Commit `docs: smb trial`.

### Task 5: Partage SMB

**Files:** Create `Sources/StellyCore/SMBMount.swift` ; Modify `Repository.swift`, `BackupRunner.swift`, `RecoverySheet.swift` ; Test `SMBTests.swift`

**Interfaces — Produces:**
```swift
protocol ShareMounting: Sendable { func mountPoint(_ d: SMBDestination, password: String) async throws -> URL }
struct SystemShares: ShareMounting        // NetFSMountURLSync, sans interface
func matches(mountedFrom: String, type: String, destination: SMBDestination) -> Bool   // statfs
```
Réutilise un montage existant qui correspond ; sinon monte (délai 60 s). N'écrit que si `statfs` confirme `smbfs` et le bon hôte et partage. Le mot de passe passe par les paramètres de `NetFS`, jamais dans l'URL.

- [ ] **Step 1: Tests** (faux `ShareMounting`, fonction `matches` pure) : `matchesHostAndShareIgnoringUserAndCase` ; `encodedSpacesAndAccentsMatch` ; `leftoverFolderIsRejected` (type `apfs`) ; `otherShareAtSameNameIsRejected` ; `unreachableShareWaitsWithoutJournal` ; `sourceContainingTheShareIsRefused` ; `vanishedMountInterrupts`.
- [ ] **Step 2:** échec, implémenter, passe.
- [ ] **Step 3:** vérifier sur le partage réel un mot de passe contenant `@ : /`. Commit `feat: smb destination`.

### Task 6: Interface

**Files:** Create `Sources/StellyBackup/DestinationFields.swift` ; Modify `TaskForm.swift`, `TasksView.swift`, `AppModel.swift`, `RestoreScreen.swift`

- [ ] **Step 1:** choix « Disque externe / Partage réseau / S3 » à la création et à « Ajouter une sauvegarde existante » ; champs correspondants ; « Tester la connexion ».
- [ ] **Step 2:** liste des tâches : libellé de destination ; « au branchement », santé et « Éjecter » réservés aux disques ; « Relire les données chaque mois (téléchargements facturés) » pour S3.
- [ ] **Step 3:** `scripts/swift.sh build` sans nouvel avertissement, tests verts. Commit `feat: destination UI`.

### Task 7: Recette

**Files:** Modify `docs/recette.md`

- [ ] **Step 1:** ajouter et exécuter avec l'utilisateur, sur son S3 (bucket dédié) et son partage : création ; sauvegarde ; restauration ; restauration en ligne de commande avec la seule fiche ; coupure Wi-Fi en cours ; destination éteinte à l'heure prévue ; mise à jour de l'app (trousseau) ; relevé du coût S3 après une semaine. L'utilisateur saisit lui-même clés et mots de passe. Commit `docs: delivery 3 acceptance`.
