<p align="center">
  <img src="Resources/mascot.jpg" alt="Stelly, la mascotte : une jeune fille aux cheveux bleu nuit et à la veste jaune, accompagnée d'un petit disque dur souriant" width="360">
</p>

<h1 align="center">Stelly Backup</h1>

<p align="center">Sauvegarde chiffrée pour macOS, avec historique. Pour être sauvegardé sans avoir à y penser.</p>

## Fonctions

- Fichiers et dossiers au choix, avec exclusions.
- Trois destinations : disque externe, partage réseau (SMB), stockage S3 ou compatible.
- Chiffrement et déduplication par [restic](https://restic.net), embarqué dans l'application.
- Historique : restaurer une version passée, dans un dossier ou à son emplacement d'origine.
- Déclenchement au branchement du disque ou selon un horaire.
- Contrôle de santé du disque, journal de chaque exécution, notifications en cas de problème.
- Icône dans la barre des menus.

## Prérequis

- macOS 15 ou plus, Apple Silicon.
- Outils en ligne de commande Swift 6.
- restic **0.20.0** (`brew install restic && brew pin restic`). Le script de build refuse une autre version ; `brew pin` empêche Homebrew de la mettre à jour.
- Un certificat de signature de code nommé « Stelly Dev » : Trousseaux d'accès, Assistant de certification, « Créer un certificat », identité « Racine auto-signée », type « Signature de code ». Sans lui, macOS redemande les autorisations à chaque build.

## Installation

```bash
sh scripts/build-app.sh
```

Le script affiche le chemin de l'application construite. Copiez-la dans `~/Applications`, puis accordez-lui l'accès complet au disque (Réglages Système, Confidentialité et sécurité). Sans cet accès, les dossiers protégés sont ignorés.

## Utilisation

1. Créez une tâche : sources, destination, rétention, déclencheurs.
2. Exportez la **fiche de récupération** et conservez-la hors de ce Mac. Elle contient le mot de passe, et la sauvegarde reste bloquée tant qu'elle n'est pas exportée.
3. Sauvegardez, puis vérifiez le résultat dans l'onglet Journal.

Les sauvegardes sont des dépôts restic ordinaires : elles restent restaurables en ligne de commande avec la fiche, même sans Stelly.

Le manuel complet est dans [`docs/manuel.md`](docs/manuel.md), et dans l'application : menu Aide, « Manuel d'utilisation ».

> **Responsabilité des sauvegardes.** Stelly Backup est fourni sans garantie. Aucune sauvegarde n'est infaillible : vous restez responsable de vos données, de la vérification de vos sauvegardes (testez des restaurations) et de leur copie sur un second support. Les auteurs ne peuvent être tenus responsables d'une perte de données. Détails dans la section 11 du manuel.

> Si vous perdez à la fois le mot de passe du trousseau et la fiche, les sauvegardes sont irrécupérables.

## Développement

```bash
sh scripts/swift.sh test
```

| Dossier | Contenu |
|---|---|
| `Sources/StellyCore` | Moteur : sauvegarde, restauration, planning, destinations |
| `Sources/StellyBackup` | Interface SwiftUI |
| `Tests` | Tests du moteur |
| `docs` | Spécifications, plans et recette |

## Licences

restic est distribué sous licence BSD 2-Clause, voir [`Resources/LICENSE-restic`](Resources/LICENSE-restic).

<p align="center">
  <img src="Resources/avatar.jpg" alt="Portrait de Stelly" width="120">
</p>
