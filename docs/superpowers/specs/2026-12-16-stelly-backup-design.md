# Stelly Backup — design

Date : 2026-12-16. Statut : approuvé le 2026-12-16.
Les points marqués **(choix Claude)** n'ont pas été demandés : à corriger librement.

## Intention

Application macOS qui sauvegarde les fichiers et dossiers choisis vers un disque externe, un disque réseau ou un stockage S3, chiffrée et journalisée, avec historique. Le but : être sauvegardé sans avoir à y penser, et pouvoir récupérer un fichier tel qu'il était à une date passée.

## Objectifs

- Sauvegarder n'importe quel fichier ou dossier choisi.
- Trois types de destination : disque externe, partage réseau, S3.
- Chiffrement de toutes les sauvegardes.
- Historique : restaurer une version passée.
- Exécution planifiée, et déclenchement automatique au branchement d'un disque désigné.
- Contrôle de santé du disque désigné à chaque connexion.
- Journal de chaque exécution.

## Hors périmètre **(choix Claude)**

- Miroir/synchronisation de dossiers.
- Clone amorçable du système, sauvegarde du système entier.
- Plusieurs utilisateurs, plusieurs Mac pilotés à distance.
- Distribution publique, App Store, notarisation : usage personnel.
- Verrouillage S3 (Object Lock) et classes d'archivage froid (Glacier).

## Anti-objectifs

- Échouer en silence : l'utilisateur se croit sauvegardé et ne l'est pas.
- Annoncer « disque sain » quand on n'a pas pu le mesurer.
- Produire des sauvegardes lisibles uniquement par Stelly Backup.

## Contraintes

- macOS 15 ou plus, Apple Silicon **(choix Claude ; le Mac de développement est en macOS 27.2, Swift 6.4)**.
- Interface en français **(choix Claude)**.
- L'accès complet au disque (Full Disk Access) doit être accordé à l'app. Aucune API publique ne donne cet état : l'app sonde un dossier protégé et guide l'utilisateur. La sonde n'est qu'une aide ; la garantie est que toute lecture refusée par restic marque l'exécution « partielle ».
- Signature avec un certificat de développement stable, sinon macOS redemande les autorisations à chaque recompilation.
- Via USB, les données SMART sont souvent inaccessibles. Constaté sur le disque USB actuellement branché (« uGreen », APFS) : SMART « Not Supported ». Pas d'outil tiers pour contourner **(choix Claude)**.
- Un disque désigné doit avoir un UUID de volume ; sinon l'app le refuse et explique pourquoi. Formats visés : APFS et Mac OS étendu **(choix Claude)**.

## Approches envisagées

1. **App Swift + moteur restic embarqué — retenue.** Chiffrement, déduplication, historique, S3 et vérification éprouvés ; dépôts restaurables en ligne de commande. Coût : dépendance à un binaire externe et lecture de sa sortie JSON.
2. **App Swift + Kopia.** Rétention et planning déjà fournis, mais en doublon avec les nôtres ; outil bien moins répandu.
3. **Moteur maison en Swift.** Aucune dépendance, mais des mois de travail et un risque réel de sauvegardes irrécupérables.

Écartée aussi : utiliser Arq (payant) sans rien construire.

## Conception

### Application

- App SwiftUI dans la barre de menus, lancée à l'ouverture de session et relancée après un plantage (`SMAppService.agent`, `KeepAlive`). « Quitter » demande confirmation : plus de sauvegarde tant que l'app est fermée. Rien ne tourne sans session ouverte **(choix Claude)**.
- Binaire restic (BSD-2) embarqué dans l'app, version figée.
- Écrans : état général, tâches, destinations, restauration, journal, réglages.

```
Barre de menus                 Fenêtre principale
┌──────────────────────────┐   ┌──────────┬───────────────────────────┐
│ ✓ Tout est sauvegardé    │   │ État     │ Documents → Disque « T7 » │
│ Documents   il y a 2 h   │   │ Tâches   │ Dernier succès : 09:12    │
│ Photos      hier         │   │ Destin.  │ Santé disque : correcte   │
│ Sauvegarder maintenant   │   │ Restaurer│ SMART : non disponible    │
│ Ouvrir…                  │   │ Journal  │                           │
└──────────────────────────┘   └──────────┴───────────────────────────┘
```

### Modèle

- **Destination** : disque externe (identifié par l'UUID du volume, jamais par son nom), partage SMB, ou S3 (AWS et compatibles : adresse du service, bucket, préfixe, clés). Chaque tâche a son propre dépôt restic chiffré (un dossier ou préfixe dans la destination) : la rétention d'une tâche ne peut pas toucher une autre. Coût : pas de déduplication entre tâches **(choix Claude)**.
- **Tâche** : sources + exclusions + une destination + déclencheurs + règle de rétention. Pour envoyer les mêmes dossiers vers deux destinations, on crée deux tâches **(choix Claude)**.
- Configuration en JSON dans `~/Library/Application Support/Stelly Backup/`. Aucun secret dedans.

### Déclencheurs

- **Planning** : toutes les N heures, quotidien ou hebdomadaire à heure fixe. L'ordonnanceur vit dans l'app et s'appuie sur la date du dernier succès : une exécution manquée (veille, Mac éteint) part au réveil ou au lancement. **(choix Claude : remplace cron ; `launchd` ne sert qu'à maintenir l'app lancée.)**
- **Branchement** : quand un disque désigné est monté, contrôle de santé puis lancement de ses tâches. Pas de relance si le dernier succès date de moins d'une heure **(choix Claude)**.
- **Manuel** : bouton « Sauvegarder maintenant ».
- Une seule exécution à la fois par dépôt ; les autres attendent. La mise en veille automatique est suspendue pendant une sauvegarde.
- Destination absente à l'heure prévue : la tâche reste en attente, ce n'est pas une erreur.

### Santé du disque (à chaque connexion)

| Contrôle | Résultat possible |
|---|---|
| Vérification du système de fichiers (`diskutil verifyVolume`) | correct / erreurs |
| Écriture puis relecture sans cache d'un fichier témoin | correct / échec, avec débit mesuré |
| Espace libre | alerte sous 10 % **(choix Claude)** |
| SMART | correct / en panne / non disponible |
| Relecture d'une partie du dépôt (`restic check --read-data-subset`) | correct / données corrompues |

- Disque externe et réseau : relecture après la sauvegarde, au plus une fois par semaine, sur 1/12 des données à tour de rôle **(choix Claude)**.
- `verifyVolume` sans démontage est à valider sur un vrai disque avant de s'y fier.
- Erreurs du système de fichiers ou échec d'écriture : **aucune écriture** sur le disque, alerte immédiate. Autres alertes : la sauvegarde a lieu et l'alerte reste affichée.
- S3 et réseau : pas de contrôle matériel. Sur S3, `restic check` mensuel sans téléchargement des données, pour éviter les frais de sortie ; relecture des données activable **(choix Claude)**.
- « Éjecter en sécurité » proposé à la fin, pas automatique **(choix Claude)**.

### Chiffrement et secrets

- Chiffrement de restic. Un mot de passe par dépôt, généré par l'app ou saisi.
- Mots de passe et clés S3/SMB dans le trousseau macOS. Jamais en argument de commande, jamais dans les journaux.
- **Mot de passe perdu = sauvegardes perdues**, et le trousseau disparaît avec le Mac. À la création d'un dépôt, l'app impose d'exporter une fiche de récupération (mot de passe, emplacement du dépôt, commande restic de restauration) à conserver hors du Mac.

### Restauration

- Choisir une tâche, une date, parcourir l'arborescence, sélectionner fichiers ou dossiers.
- Restauration par défaut dans un nouveau dossier ; écraser l'original demande une confirmation **(choix Claude)**.
- Ajout d'un dépôt existant (nouveau Mac) avec son mot de passe.

### Rétention **(choix Claude)**

7 quotidiennes, 4 hebdomadaires, 12 mensuelles, modifiable par tâche (`restic forget`, puis `prune` au plus une fois par semaine).

### Journal et alertes

- Une entrée par exécution : tâche, déclencheur, début, fin, résultat, fichiers et octets ajoutés, erreurs détaillées, résultat santé. Conservation 90 jours **(choix Claude)**.
- Résultats : réussi, partiel (fichiers illisibles), échec, interrompu.
- Notification macOS sur échec, sauvegarde partielle ou alerte santé.
- Notification si une tâche n'a pas réussi depuis 7 jours, réglable **(choix Claude)**. L'icône de la barre de menus change d'état.

### Cas d'erreur

- Disque débranché en cours de route : exécution « interrompue », reprise au prochain branchement, verrou périmé retiré par `restic unlock` avant l'exécution suivante (sans `--remove-all`).
- Partage réseau : l'app le monte elle-même et vérifie que le chemin est bien le partage attendu avant d'écrire. restic est moins éprouvé sur SMB qu'en local : test réel avant la livraison 3, repli sur SFTP si échec **(choix Claude)**.
- S3 inaccessible : nouvelles tentatives espacées, puis échec journalisé.
- Source disparue : signalée, jamais ignorée.

### Vérification

- Tests automatisés avec le vrai restic sur dossiers temporaires : sauvegarde, restauration comparée octet par octet, rétention, mauvais mot de passe.
- Disques simulés par images `hdiutil` pour le branchement, le débranchement et le disque plein.
- S3 testé contre un serveur compatible local.
- Recette manuelle sur un vrai disque USB.

## Ordre de livraison **(choix Claude)**

1. Moteur et journal : sauvegarde et restauration vers un disque externe.
2. Automatisation : branchement, santé, planning, notifications.
3. Destinations réseau et S3.

## Laissé au réalisateur

Découpage du code, mise en page détaillée des écrans, format exact du journal, façon de transmettre les secrets à restic, organisation du projet (SwiftPM ou Xcode).
