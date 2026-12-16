# Stelly Backup — Livraison 1 (moteur, journal, disque externe) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** App de barre de menus qui sauvegarde et restaure des dossiers vers un disque externe, chiffrés, avec historique et journal, à la demande.

**Architecture:** Bibliothèque `StellyCore` (toute la logique, testée avec le vrai restic) et exécutable `StellyBackup` (SwiftUI, sans logique métier). restic est lancé en sous-processus, secrets par variables d'environnement, sortie JSON.

**Tech Stack:** Swift 6.4 / SwiftPM (Command Line Tools, sans Xcode), SwiftUI, Swift Testing, restic 0.20.0, trousseau macOS, `hdiutil` pour les tests.

**Spec:** `docs/superpowers/specs/2026-12-16-stelly-backup-design.md`

Livraisons suivantes, plans séparés : **2** branchement, santé, planning, `SMAppService`, notifications ; **3** SMB et S3.

## Global Constraints

- macOS 15 ou plus, Apple Silicon. Interface en français.
- Pas de Xcode : les macros SwiftUI (`@State`, `@Entry`, `#Preview`) ne compilent pas. Utiliser `ObservableObject`, `@Published`, `@StateObject`, `@Binding`.
- restic 0.20.0, BSD-2 (licence copiée dans l'app).
- Aucun secret en argument de processus, dans la configuration ou dans le journal.
- Destination disque = UUID de volume, jamais le nom. Volume absent : aucune écriture. Volume sans UUID : refusé avec explication.
- Un dépôt restic par tâche.
- Rétention par défaut : 7 quotidiennes, 4 hebdomadaires, 12 mensuelles ; `prune` au plus une fois par semaine.
- Journal conservé 90 jours ; résultats : réussi, partiel, échec, interrompu.
- Identifiant d'app `local.stelly.backup` ; données dans `~/Library/Application Support/Stelly Backup/`.
- Fichiers de moins de 500 lignes. Commits sans ligne `Co-Authored-By`.

## Review Focus

1. Nom de fichier avec `[`, `*`, `?`, espaces ou accents : la restauration rend exactement ce fichier (tâche 6).
2. Disque plein pendant la sauvegarde : « échec » avec message clair, jamais « réussi » (tâche 5).
3. Disque arraché en pleine sauvegarde : « interrompu », la suivante réussit (tâche 5).
4. Double clic sur « Sauvegarder maintenant » : une seule exécution (tâche 5).
5. Dossier source contenant le dépôt (ex. tout le disque cible) : refusé avant de démarrer (tâche 5).

## Fichiers

```
Package.swift, .gitignore, scripts/build-app.sh, Resources/Info.plist
Sources/StellyCore/   ResticClient, Models, ConfigStore, Journal, Secrets,
                      RecoverySheet, Volumes, Repository, BackupRunner, Restore, FullDiskAccess
Sources/StellyBackup/ StellyApp, AppModel, MenuView, TasksView, RestoreView, JournalView
Tests/StellyCoreTests/ un fichier par composant + Support.swift (dossiers et images disque temporaires)
```

---

### Task 1: Socle et client restic

**Files:** Create `Package.swift`, `.gitignore` (`.build/`, `dist/`), `Sources/StellyCore/ResticClient.swift`, `Tests/StellyCoreTests/{Support,ResticClientTests}.swift`

**Interfaces — Produces:**
```swift
struct ResticRepo: Sendable { let path: String; let password: String }
struct ResticResult: Sendable { let exitCode: Int32; let lines: [Data]; let stderr: String }
struct ResticClient: Sendable {
  init(binary: URL)
  func run(_ args: [String], repo: ResticRepo) async throws -> ResticResult
}
// Support.swift
func tempDir() throws -> URL
func testClient() -> ResticClient   // RESTIC_BINARY, sinon /opt/homebrew/bin/restic
```

- [ ] **Step 1:** `git init`, puis installer restic (`brew install restic`, téléchargement : accord de l'utilisateur requis). `restic version` doit afficher `restic 0.20.0`.
- [ ] **Step 2:** `Package.swift` : tools 6.0, `.macOS(.v15)`, cibles `StellyCore`, `StellyBackup` (exécutable, `main` minimal), `StellyCoreTests`.
- [ ] **Step 3: Tests qui échouent**
```swift
@Test func initThenSnapshotsIsEmpty() async throws {
  let repo = ResticRepo(path: try tempDir().path, password: "pw")
  #expect(try await testClient().run(["init", "--json"], repo: repo).exitCode == 0)
  let r = try await testClient().run(["snapshots", "--json"], repo: repo)
  #expect(r.exitCode == 0)
}
@Test func wrongPasswordExits12() async throws { /* init avec "pw", `cat config` avec "x" → exitCode == 12 */ }
@Test func missingRepoExits10() async throws { /* `cat config` sur dossier vide → exitCode == 10 */ }
@Test func largeOutputDoesNotDeadlock() async throws { /* 5 000 fichiers, `backup --json -v -v` → exitCode == 0, lines.count > 5000 */ }
```
- [ ] **Step 4:** Implémenter `run` : `Process`, environnement = `RESTIC_REPOSITORY`, `RESTIC_PASSWORD`, `HOME`, `PATH` ; lire stdout et stderr en parallèle ; annulation de la `Task` → `interrupt()`.
- [ ] **Step 5:** `swift test` → tout passe. Commit `feat: restic client`.

### Task 2: Modèles, configuration, journal

**Files:** Create `Sources/StellyCore/{Models,ConfigStore,Journal}.swift`, `Tests/StellyCoreTests/StoreTests.swift`

**Interfaces — Produces:**
```swift
struct Retention: Codable, Equatable { var daily = 7, weekly = 4, monthly = 12 }
struct DiskDestination: Codable, Equatable { var volumeUUID: String; var volumeName: String; var folder: String } // "StellyBackup/<taskID>"
struct BackupTask: Codable, Identifiable, Equatable {
  var id: UUID; var name: String; var sources: [String]; var excludes: [String]
  var destination: DiskDestination; var retention: Retention
  var recoveryExported: Bool; var lastSuccess: Date?; var lastPrune: Date?
}
struct ConfigStore { init(directory: URL); func load() throws -> [BackupTask]; func save(_:[BackupTask]) throws }
enum RunStatus: String, Codable { case running, success, partial, failed, interrupted }
struct RunRecord: Codable, Identifiable {
  var id: UUID; var taskID: UUID; var taskName: String; var trigger: String
  var start: Date; var end: Date?; var status: RunStatus
  var filesNew, filesChanged: Int; var bytesAdded: Int64; var errors: [String]
}
struct Journal {
  init(directory: URL)
  func write(_ r: RunRecord) throws            // un fichier JSON par exécution, écriture atomique
  func all() throws -> [RunRecord]             // plus récent d'abord
  func recover(now: Date) throws               // running → interrupted ; supprime > 90 jours
}
```
`BackupTask` par défaut : `excludes = [".Trash", ".DS_Store", "Library/Caches"]`.

- [ ] **Step 1: Tests qui échouent :** `configRoundTrips` ; `missingConfigIsEmpty` ; `corruptConfigThrows` (ne jamais écraser par une liste vide) ; `recoverMarksRunningAsInterrupted` ; `recoverPurgesAfter90Days` (89 jours gardé, 91 supprimé).
- [ ] **Step 2:** `swift test` → échec de compilation.
- [ ] **Step 3:** Implémenter les signatures ci-dessus.
- [ ] **Step 4:** `swift test` → passe. Commit `feat: config and journal`.

### Task 3: Secrets et fiche de récupération

**Files:** Create `Sources/StellyCore/{Secrets,RecoverySheet}.swift`, `Tests/StellyCoreTests/SecretsTests.swift`

**Interfaces — Produces:**
```swift
protocol SecretStore: Sendable { func get(_ id: UUID) throws -> String?; func set(_ v: String, for id: UUID) throws; func delete(_ id: UUID) throws }
struct KeychainStore: SecretStore            // mot de passe générique, service "local.stelly.backup"
final class MemoryStore: SecretStore         // tests
func generatePassword() -> String            // 32 caractères, SecRandomCopyBytes
func recoverySheet(task: BackupTask, password: String) -> String
```

- [ ] **Step 1: Tests :** `passwordIs32CharsAndUnique` ; `recoverySheetContainsPasswordVolumeFolderAndCommand` (contient `restic -r "/Volumes/<volumeName>/<folder>" restore latest --target`) ; `memoryStoreRoundTrips`.
- [ ] **Step 2:** Implémenter. Le vrai trousseau est vérifié en recette (tâche 8), pas en test automatique.
- [ ] **Step 3:** `swift test` → passe. Commit `feat: secrets and recovery sheet`.

### Task 4: Volumes et dépôts

**Files:** Create `Sources/StellyCore/{Volumes,Repository}.swift`, `Tests/StellyCoreTests/RepositoryTests.swift` ; Modify `Support.swift`

**Interfaces — Produces:**
```swift
struct Volume: Equatable { let uuid: String; let name: String; let url: URL }
protocol VolumeLocating: Sendable { func mounted() -> [Volume]; func volume(uuid: String) -> Volume? }
struct SystemVolumes: VolumeLocating      // FileManager.mountedVolumeURLs + .volumeUUIDStringKey
enum RepoError: Error, Equatable { case volumeAbsent, noVolumeUUID, wrongPassword, notARepository, restic(String) }
struct Repository {
  static func resolve(_ d: DiskDestination, volumes: VolumeLocating, password: String) throws -> ResticRepo
  static func create(_ repo: ResticRepo, client: ResticClient) async throws      // init
  static func attach(_ repo: ResticRepo, client: ResticClient) async throws      // cat config : 10, 12
}
// Support.swift
struct DiskImage { init(sizeMB: Int) throws; let mount: URL; let uuid: String; func detach() throws } // hdiutil, APFS
```

- [ ] **Step 1: Tests :** `resolveFindsDiskByUUID` (image réelle) ; `resolveThrowsVolumeAbsentAfterDetachAndCreatesNothing` (le chemin `/Volumes/<nom>` n'existe pas après coup) ; `attachWrongPassword` → `.wrongPassword` ; `attachEmptyFolder` → `.notARepository`.
- [ ] **Step 2:** Implémenter. `resolve` ne crée aucun dossier ; il joint `volume.url` et `folder`.
- [ ] **Step 3:** `swift test` → passe. Commit `feat: volumes and repository`.

### Task 5: Exécution d'une sauvegarde

**Files:** Create `Sources/StellyCore/BackupRunner.swift`, `Tests/StellyCoreTests/BackupRunnerTests.swift`

**Interfaces — Produces:**
```swift
enum RunError: Error, Equatable { case alreadyRunning, recoveryNotExported, sourceContainsRepository, noPassword }
actor BackupRunner {
  init(client: ResticClient, secrets: SecretStore, volumes: VolumeLocating, journal: Journal)
  func run(_ task: BackupTask, trigger: String, now: Date) async throws -> (RunRecord, BackupTask)
  // retourne la tâche avec lastSuccess / lastPrune à jour ; l'appelant la sauvegarde
}
```
Déroulé : refus (`RunError`) → enregistrement `running` → `unlock` (sans `--remove-all`) → `backup --json --tag stelly --exclude … <sources>` → `forget --tag stelly --group-by "" --keep-daily N --keep-weekly N --keep-monthly N`, avec `--prune` si `lastPrune` a plus de 7 jours → enregistrement final. Veille suspendue avec `ProcessInfo.beginActivity`.

Résultat : exit 0 → `success` ; 3 → `partial` ; dépôt ou volume disparu pendant l'exécution, ou annulation → `interrupted` ; autre → `failed`. `errors` = messages `error` de restic et dernières lignes de stderr, mot de passe expurgé. Source absente : listée dans `errors`, résultat au mieux `partial` ; toutes absentes → `failed`. Un échec de `forget` donne `partial`.

- [ ] **Step 1: Tests qui échouent**
  - `successfulBackupRecordsCountsAndLastSuccess` (2 fichiers → `filesNew == 2`)
  - `unreadableFileGivesPartial` (chmod 000)
  - `missingSourceGivesPartialAndIsListed` ; `allSourcesMissingFails`
  - `refusesWithoutRecoveryExport`
  - `refusesWhenSourceContainsRepository` → `.sourceContainsRepository` (comparer les chemins résolus)
  - `secondConcurrentRunThrowsAlreadyRunning`
  - `diskFullFails` (image 20 Mo, 60 Mo de données aléatoires → `failed`, `errors` non vide)
  - `detachDuringRunIsInterruptedAndNextRunSucceeds` (`hdiutil detach -force`, puis rattacher la même image)
  - `passwordNeverInJournal`
  - `retentionKeepsOneSnapshotPerDay` (trois runs le même jour → 1 instantané)
- [ ] **Step 2:** `swift test` → échecs.
- [ ] **Step 3:** Implémenter. L'ensemble des tâches en cours est inséré avant le premier `await` (réentrance d'actor).
- [ ] **Step 4:** `swift test` → passe. Commit `feat: backup runner`.

### Task 6: Restauration

**Files:** Create `Sources/StellyCore/Restore.swift`, `Tests/StellyCoreTests/RestoreTests.swift`

**Interfaces — Produces:**
```swift
struct Snapshot: Identifiable { let id: String; let time: Date; let paths: [String] }
struct Node: Identifiable { var id: String { path }; let name, path: String; let isDirectory: Bool; let size: Int64 }
enum RestoreTarget: Equatable { case newFolder(parent: URL), originalLocation }
struct Restorer {
  init(client: ResticClient)
  func snapshots(_ repo: ResticRepo) async throws -> [Snapshot]                         // plus récent d'abord
  func list(_ repo: ResticRepo, snapshot: String, path: String) async throws -> [Node]  // enfants directs
  func restore(_ repo: ResticRepo, snapshot: String, paths: [String], to: RestoreTarget, now: Date) async throws -> URL
}
func escapePattern(_ path: String) -> String   // échappe \ * ? [ pour --include
```
`newFolder` crée `Restauration Stelly <aaaa-MM-jj HH-mm-ss>` ; `originalLocation` utilise `--target /`. Liste `paths` vide : erreur (sinon restic restaure tout).

- [ ] **Step 1: Tests :** `restoredBytesMatchOriginal` ; `olderSnapshotRestoresOlderContent` ; `listShowsOnlyDirectChildren` ; `specialNamesRestoreExactly` avec `a[1].txt`, `a1.txt`, `x*y.txt`, `été 2026.txt` (restaurer `a[1].txt` ne ramène pas `a1.txt`) ; `emptySelectionThrows`.
- [ ] **Step 2:** `swift test` → échecs.
- [ ] **Step 3:** Implémenter (`snapshots --json`, `ls --json <id> <dir>`, `restore <id> --target T --include …`).
- [ ] **Step 4:** `swift test` → passe. Commit `feat: restore`.

### Task 7: Interface

**Files:** Create `Sources/StellyBackup/{StellyApp,AppModel,MenuView,TasksView,RestoreView,JournalView}.swift`, `Sources/StellyCore/FullDiskAccess.swift`

**Interfaces — Consumes:** tout ce qui précède. **Produces:** `func hasFullDiskAccess(probe: URL) -> Bool` (défaut : `~/Library/Application Support/com.apple.TCC/TCC.db` ; faux seulement sur refus de permission).

- [ ] **Step 1: Test** `probeReadableIsTrueAndDeniedIsFalse` (fichier temporaire, puis chmod 000) ; implémenter ; `swift test` passe.
- [ ] **Step 2:** `AppModel: ObservableObject` (`@MainActor`) : tâches, journal, tâches en cours ; `journal.recover` au lancement ; `backupNow(taskID)`.
- [ ] **Step 3:** `MenuBarExtra` : état général (« Tout est sauvegardé » seulement si chaque tâche a un dernier résultat `success`), une ligne par tâche, « Sauvegarder maintenant », « Ouvrir… », « Quitter » avec confirmation.
- [ ] **Step 4:** Fenêtre Tâches : création (nom, sources, exclusions, disque parmi les volumes externes avec UUID, rétention, mot de passe généré ou saisi), export obligatoire de la fiche (`NSSavePanel`) qui passe `recoveryExported` à vrai ; « Ajouter un dépôt existant » (`attach`) ; suppression d'une tâche (le dépôt reste sur le disque, le dire).
- [ ] **Step 5:** Fenêtre Restaurer (tâche → date → arborescence → sélection ; écrasement de l'original avec confirmation) et Journal (liste, détail des erreurs). Bandeau Full Disk Access avec bouton vers Réglages Système.
- [ ] **Step 6:** `swift build` sans avertissement, `swift test` passe. Commit `feat: menu bar UI`.

### Task 8: Paquet `.app`, signature, recette

**Files:** Create `scripts/build-app.sh`, `Resources/Info.plist`, `Resources/LICENSE-restic`, `docs/recette.md` ; Modify `AppModel.swift` (restic pris dans `Bundle.main`, repli de développement sur Homebrew)

- [ ] **Step 1:** L'utilisateur crée un certificat auto-signé « Stelly Dev » (Trousseaux d'accès → Assistant de certification → type « Signature de code »). Aucun certificat n'existe aujourd'hui ; sans identité stable, macOS redemande les autorisations à chaque recompilation.
- [ ] **Step 2:** `build-app.sh` : `swift build -c release`, assembler `dist/Stelly Backup.app` (`LSUIElement`, `local.stelly.backup`), copier restic et sa licence, `codesign --force --sign "${SIGN_ID:-Stelly Dev}"` le binaire restic puis l'app.
- [ ] **Step 3:** `codesign --verify --deep --strict "dist/Stelly Backup.app"` → aucune sortie, code 0.
- [ ] **Step 4:** `docs/recette.md`, exécutée sur le disque « uGreen » : accorder l'accès complet au disque ; créer une tâche ; exporter la fiche ; sauvegarder ; modifier et re-sauvegarder ; restaurer l'ancienne version ; débrancher puis « Sauvegarder maintenant » (message clair, rien créé dans `/Volumes`) ; relancer l'app après reconstruction (pas de nouvelle demande trousseau) ; restaurer en ligne de commande avec la seule fiche.
- [ ] **Step 5:** Commit `feat: app bundle and acceptance checklist`.
