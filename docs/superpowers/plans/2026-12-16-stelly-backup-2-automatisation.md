# Stelly Backup — Livraison 2 (branchement, santé, planning, notifications) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Les sauvegardes partent seules (branchement du disque ou horaire), après contrôle de santé du disque, et tout problème est signalé.

**Architecture:** Les décisions (quoi lancer, quand, faut-il écrire, faut-il prévenir) sont des fonctions ou un acteur de `StellyCore`, testés sans interface. L'app ne fait que relayer les événements macOS (montage, réveil, minuterie) et afficher.

**Tech Stack:** comme la livraison 1, plus `diskutil`, `NSWorkspace`, `UserNotifications`, `SMAppService`.

**Spec:** `docs/superpowers/specs/2026-12-16-stelly-backup-design.md`

## Global Constraints

- Celles du plan 1 restent valables (macOS 15+, français, sans macros SwiftUI, secrets jamais en argument ni au journal, fichiers < 500 lignes, commits sans `Co-Authored-By`).
- Compiler et tester avec `scripts/swift.sh`, jamais dans le dossier du projet (iCloud). Vérifier `df -h ~` avant de commencer : moins de 5 Go libres, s'arrêter et le signaler.
- Un `tasks.json` de la livraison 1 doit se charger tel quel : tout nouveau champ est optionnel.
- Aucun sous-processus via `Process` : accents décomposés, `waitUntilExit` qui bloque.
- Jamais de rétention après une sauvegarde partielle ni après une relecture en échec.
- Erreurs du système de fichiers ou échec d'écriture : **aucune écriture** sur le disque, alerte immédiate.
- Pas de relance au branchement si le dernier succès a moins d'une heure.
- Alerte espace libre sous 10 %. SMART indisponible s'affiche « non disponible », jamais « sain ».
- Relecture : au plus une fois par semaine, 1/12 des données à tour de rôle. Alerte sans succès depuis 7 jours, réglable.

## Review Focus

1. `tasks.json` de la livraison 1 : chargé sans perte (tâche 2).
2. Mac endormi plusieurs jours : une seule exécution de rattrapage, pas une par jour manqué (tâche 2).
3. Disque branché et débranché en rafale : jamais deux contrôles ni deux sauvegardes en même temps (tâche 5).
4. Heure inexistante au passage à l'heure d'été : la tâche part quand même, une fois (tâche 2).
5. Disque plein pendant le test d'écriture : « plein », pas « en panne » : les écritures ne sont pas interdites (tâche 3).

## Fichiers

```
Sources/StellyCore/   Subprocess (extrait de ResticClient), Schedule, DiskHealth,
                      HealthStore, Coordinator, Alerts
Sources/StellyBackup/ Lifecycle (délégué, montage, réveil, minuterie), Notifier,
                      LoginAgent, AutomationView
Resources/local.stelly.backup.agent.plist
```

---

### Task 1: Exécuteur de sous-processus partagé

**Files:** Create `Sources/StellyCore/Subprocess.swift` ; Modify `ResticClient.swift` ; Test `Tests/StellyCoreTests/SubprocessTests.swift`

**Interfaces — Produces:**
```swift
struct ProcessResult: Sendable { let exitCode: Int32; let stdout: Data; let stderr: Data }
func runProcess(_ path: String, _ args: [String], environment: [String], killAfter: Duration) async throws -> ProcessResult
```
`ResticClient.run` garde sa signature et s'appuie dessus.

- [ ] **Step 1:** `git checkout -b livraison-2`, committer ce plan.
- [ ] **Step 2: Test** `capturesBothStreamsAndExitCode` (`/bin/sh -c 'echo a; echo b >&2; exit 3'`) ; échec de compilation.
- [ ] **Step 3:** Déplacer `spawn`, `Child`, `readToEnd` ; `SpawnError` perd la mention de restic dans son message au profit du chemin lancé.
- [ ] **Step 4:** `scripts/swift.sh test` → tout passe. Commit `refactor: shared subprocess runner`.

### Task 2: Planning

**Files:** Create `Sources/StellyCore/Schedule.swift` ; Modify `Models.swift` ; Test `ScheduleTests.swift`

**Interfaces — Produces:**
```swift
enum Schedule: Codable, Equatable, Sendable { case everyHours(Int), daily(hour: Int, minute: Int), weekly(weekday: Int, hour: Int, minute: Int) }
// BackupTask : var schedule: Schedule?; var runOnConnect: Bool?; var staleAfterDays: Int?; var lastCheck: Date?; var checkPart: Int?
func isDue(_ task: BackupTask, records: [RunRecord], now: Date, calendar: Calendar) -> Bool
```
Règle : `daily`/`weekly` sont dus si aucune tentative depuis la dernière échéance passée. `everyHours(n)` est dû n heures après la dernière tentative. Une tentative `failed` ou `interrupted` est rejouée après 1 h. Une `partial` compte comme faite. Sans `schedule`, jamais dû.

- [ ] **Step 1: Tests :** `deliveryOneConfigStillLoads` (JSON écrit en dur sans les nouveaux champs) ; `dailyDueOnceAfterSleepingThreeDays` ; `notDueBeforeTheHour` ; `failedAttemptRetriesAfterOneHourNotBefore` ; `partialIsNotRetriedUntilNextOccurrence` ; `springForwardStillRunsOnce` (Europe/Brussels, 02:30 le jour du changement) ; `weeklyHonoursWeekday`.
- [ ] **Step 2:** échec. **Step 3:** implémenter avec `Calendar.nextDate(after:matching:matchingPolicy: .nextTime, direction: .backward)`. **Step 4:** tout passe. Commit `feat: schedule`.

### Task 3: Santé du disque

**Files:** Create `Sources/StellyCore/{DiskHealth,HealthStore}.swift` ; Test `DiskHealthTests.swift`

**Interfaces — Consumes:** `runProcess`, `Volume`. **Produces:**
```swift
enum CheckState: String, Codable { case ok, bad, unavailable }
struct HealthReport: Codable, Equatable { var volumeUUID: String; var date: Date
  var fileSystem: CheckState; var write: CheckState; var smart: CheckState
  var freeRatio: Double; var writeMBps: Double?; var messages: [String]
  var canWrite: Bool }          // faux si fileSystem == .bad ou write == .bad
struct DiskHealth { var diskutil: String = "/usr/sbin/diskutil"; func check(_ v: Volume, now: Date) async -> HealthReport }
struct HealthStore { init(directory: URL); func save(_:HealthReport) throws; func latest(_ uuid: String) -> HealthReport? }
```
Détails décisifs :
- `diskutil verifyVolume <point de montage>` (vérifié sur image APFS : marche monté, sans droits admin). Lire la ligne `File system check exit code is N` : 0 → ok, autre → bad, absente → unavailable.
- SMART : clé `SMARTStatus` de `diskutil info -plist` ; `Verified` → ok, `Failing` → bad, sinon unavailable.
- Écriture : 8 Mo aléatoires à la racine, `F_FULLFSYNC`, relecture avec `F_NOCACHE`, comparaison, fichier supprimé dans tous les cas. `ENOSPC` → write = unavailable + message « Disque plein ».

- [ ] **Step 1: Tests** (faux `diskutil` = script shell ; image disque réelle pour l'écriture) : `cleanDiskCanWrite` ; `fsckErrorsForbidWriting` ; `missingExitLineIsUnavailableNotOk` ; `smartNotSupportedIsUnavailable` ; `fullDiskIsNotReportedBroken` ; `readOnlyVolumeForbidsWriting` (image attachée `-readonly`) ; `probeFileNeverLeftBehind` ; `lowSpaceAddsMessage`.
- [ ] **Step 2:** échec. **Step 3:** implémenter. **Step 4:** passe. Commit `feat: disk health`.

### Task 4: Relecture du dépôt et refus journalisés

**Files:** Modify `BackupRunner.swift` ; Test `BackupRunnerTests.swift`

**Interfaces — Produces:** `run(_:trigger:now:health: String? = nil)` ; `RunRecord.health: String?` (résumé fourni par le coordinateur).

Déroulé : backup → si `success` et `lastCheck` a plus de 7 jours : `check --read-data-subset=<checkPart+1>/12` → `forget` seulement si la relecture passe. Échec de relecture : `failed`, premier message « Données corrompues dans la sauvegarde. », `lastSuccess` inchangé. Les refus `noPassword` et `sourceContainsRepository` écrivent une entrée `failed` avant de lever, sauf `trigger == "manuel"`.

- [ ] **Step 1: Tests :** `firstSuccessChecksPartOneThenWaitsAWeek` ; `partRotatesAfterTwelve` ; `corruptPackFailsAndSkipsForget` (écraser des octets d'un fichier sous `data/`) ; `scheduledRefusalIsJournalled` ; `manualRefusalIsNot`.
- [ ] **Step 2:** échec. **Step 3:** implémenter. **Step 4:** passe. Commit `feat: repository verification`.

### Task 5: Coordinateur

**Files:** Create `Sources/StellyCore/Coordinator.swift` ; Test `CoordinatorTests.swift`

**Interfaces — Consumes:** `BackupRunner`, `DiskHealth`, `isDue`, `ConfigStore`, `HealthStore`, `VolumeLocating`. **Produces:**
```swift
enum Trigger: String { case manual = "manuel", schedule = "planning", connect = "branchement" }
actor Coordinator {
  func volumesChanged(now: Date) async          // nouveaux disques désignés → santé → tâches runOnConnect
  func tick(now: Date) async                    // tâches dues dont le disque est là
  func backupNow(_ taskID: UUID, now: Date) async throws
  func stopAll() async                          // annule et attend
  var events: AsyncStream<Event> { get }        // .started, .finished(RunRecord), .health(HealthReport), .refused(taskID, Error)
}
```
Les travaux passent par une file unique, un à la fois. Santé obligatoire une fois par connexion, avant toute écriture, bouton manuel compris. `canWrite == false` : tâches sautées, événement d'alerte. Disque absent : rien, aucune entrée au journal. Le coordinateur est le seul à écrire `lastSuccess`/`lastPrune`/`lastCheck` dans la configuration.

- [ ] **Step 1: Tests** (`FakeVolumes`, santé injectée) : `connectChecksHealthThenRunsFlaggedTasks` ; `unhealthyDiskIsNeverWritten` (aucun instantané, y compris par `backupNow`) ; `noRerunWithinOneHour` ; `reconnectChecksAgain` ; `rapidChangesNeverOverlap` (20 appels concurrents → une santé, une sauvegarde) ; `absentDiskLeavesNoTrace` ; `dueTaskRunsOnTick` ; `editsMadeDuringARunSurvive`.
- [ ] **Step 2:** échec. **Step 3:** implémenter. **Step 4:** passe. Commit `feat: coordinator`.

### Task 6: Alertes

**Files:** Create `Sources/StellyCore/Alerts.swift`, `Sources/StellyBackup/Notifier.swift` ; Modify `Status.swift` ; Test `AlertsTests.swift`

**Interfaces — Produces:**
```swift
struct Alert: Equatable { let id: String; let title: String; let body: String }
func alerts(for event: Coordinator.Event, task: BackupTask?) -> [Alert]
func staleAlerts(_ tasks: [BackupTask], now: Date, alreadySent: [UUID: Date]) -> [Alert]   // au plus une par jour
```
`isAllBackedUp` utilise `staleAfterDays ?? 7` et devient faux si un disque désigné a un rapport avec alerte.

- [ ] **Step 1: Tests :** `failureAndPartialNotifySuccessDoesNot` ; `badDiskNotifies` ; `staleAfterSevenDaysOncePerDay` ; `neverSucceededTaskIsStaleFromItsFirstAttempt` ; `healthWarningMeansNotAllBackedUp`.
- [ ] **Step 2:** échec. **Step 3:** implémenter ; `Notifier` enveloppe `UNUserNotificationCenter` (autorisation demandée au premier lancement ; refusée → bandeau dans la fenêtre). **Step 4:** passe. Commit `feat: alerts`.

### Task 7: Cycle de vie de l'app

**Files:** Create `Sources/StellyBackup/{Lifecycle,LoginAgent}.swift`, `Resources/local.stelly.backup.agent.plist` ; Modify `AppModel.swift`, `StellyApp.swift`, `scripts/build-app.sh`

**Interfaces — Consumes:** `Coordinator`. `AppModel.backupNow` passe par lui ; `BackupRunner` n'est plus appelé par l'app.

- [ ] **Step 1:** `NSApplicationDelegate` : `volumesChanged` au lancement et sur `didMount`/`didUnmount` ; `tick` toutes les 60 s et sur `didWake`.
- [ ] **Step 2:** `applicationShouldTerminate` → `stopAll()` puis `.terminateNow` (couvre Cmd-Q et la fermeture de session). Seconde instance : quitter avec le code 0.
- [ ] **Step 3:** Agent `BundleProgram`, `RunAtLoad`, `KeepAlive = {SuccessfulExit: false}`, copié dans `Contents/Library/LaunchAgents` ; réglage « Lancer à l'ouverture de session » → `SMAppService.agent(plistName:)`. L'activer modifie le système : **accord de l'utilisateur** avant de l'enregistrer.
- [ ] **Step 3 bis (recette livraison 1) :** après une mise à jour de l'app, le trousseau redemande l'accès (certificat auto-signé, sans identifiant d'équipe). Au lancement, lire chaque mot de passe sans interface (`kSecUseAuthenticationUI` = échec) ; si refusé, notifier « Stelly a besoin de ton autorisation » au lieu de laisser une sauvegarde planifiée bloquée.
- [ ] **Step 4:** Prérequis : certificat « Stelly Dev ». Si `register()` échoue, noter l'erreur exacte et proposer un plist dans `~/Library/LaunchAgents`.
- [ ] **Step 5:** `scripts/build-app.sh` réussit ; `kill -9` de l'app → relancée ; « Quitter » → pas relancée. Commit `feat: background lifecycle`.

### Task 8: Interface et recette

**Files:** Create `Sources/StellyBackup/AutomationView.swift` ; Modify `TaskForm.swift`, `TasksView.swift`, `MenuView.swift`, `docs/recette.md`

- [ ] **Step 1:** Feuille « Automatisation… » par tâche, **y compris les tâches existantes** : au branchement, horaire, seuil d'alerte. Mêmes champs à la création, « au branchement » coché par défaut.
- [ ] **Step 2:** Santé par disque : système de fichiers, écriture et débit, espace libre, SMART (« non disponible »), date. Bouton « Éjecter en sécurité » (`NSWorkspace.unmountAndEjectDevice`), inactif pendant une sauvegarde.
- [ ] **Step 2 bis (recette livraison 1) :** dans Restaurer, afficher la liste des éléments cochés ; vider la sélection après une restauration ; signaler un élément déjà inclus par son dossier coché. Ajouter aussi le renommage d'une tâche dans « Automatisation… ».
- [ ] **Step 3:** `scripts/swift.sh build` sans avertissement, tests verts.
- [ ] **Step 4:** Recette sur « uGreen » : branchement → santé puis sauvegarde sans rien toucher ; rebrancher aussitôt → santé seule ; veille au-delà de l'heure prévue → une sauvegarde au réveil ; débrancher en cours → notification, reprise au rebranchement ; redémarrer le Mac → app présente ; noter la durée de `verifyVolume` sur le vrai disque et toute demande d'autorisation macOS. Commit `feat: automation UI`.
