# Manuel d'utilisation de Stelly Backup

> **Avertissement sur la responsabilité des sauvegardes.** Stelly Backup est fourni « en l'état », sans garantie d'aucune sorte. Aucune sauvegarde n'est infaillible : un disque peut tomber en panne, un réseau couper, un logiciel contenir des défauts. Vous restez seul responsable de vos données, du choix de ce que vous sauvegardez et de la vérification que vos sauvegardes sont complètes et restaurables. Les auteurs de Stelly Backup ne peuvent être tenus responsables d'une perte, d'une corruption ou d'une indisponibilité de données, ni de leurs conséquences, quelle qu'en soit la cause. Testez régulièrement une restauration, et gardez une seconde copie de vos données importantes, au mieux sur un autre support et dans un autre lieu.

## 1. Présentation

Stelly Backup copie vos fichiers et dossiers vers une destination de votre choix, de façon chiffrée, en gardant l'historique : vous pouvez retrouver un fichier tel qu'il était il y a une semaine ou un mois. Le moteur est [restic](https://restic.net), embarqué dans l'application.

Trois destinations sont possibles :

- un **disque externe** ;
- un **partage réseau** (SMB), par exemple un NAS ;
- un **stockage S3** ou compatible (AWS S3, MinIO, etc.).

L'application vit dans la barre des menus et dans une fenêtre principale à trois pages : **Tâches**, **Restaurer** et **Journal**.

## 2. Avant de commencer

1. Placez l'application dans `~/Applications`.
2. Accordez-lui l'**accès complet au disque** : Réglages Système, Confidentialité et sécurité, Accès complet au disque. Sans cet accès, les dossiers protégés sont ignorés, et un bandeau vous le rappelle dans l'application.
3. Au premier lancement, macOS demande l'accès au trousseau. Cliquez sur « Autoriser… », puis choisissez **« Toujours autoriser »**. Tant que ce n'est pas fait, les sauvegardes automatiques restent suspendues.

## 3. Créer une tâche

Une tâche regroupe ce que l'on sauvegarde, où, combien de temps on garde l'historique, et quand.

1. Cliquez sur **+ Nouvelle tâche**.
2. Donnez-lui un **nom**.
3. Avec **Ajouter…**, choisissez les fichiers et dossiers à sauvegarder. **Retirer** enlève un élément.
4. Choisissez la **destination** (voir ci-dessous).
5. Réglez la **rétention** : nombre de versions quotidiennes (7 par défaut), hebdomadaires (4) et mensuelles (12). Les versions plus anciennes sont supprimées automatiquement.
6. Réglez l'**automatisation** si vous le souhaitez (section 5).
7. Notez le **mot de passe** du dépôt affiché, puis cliquez sur **Créer**.

Par défaut, les éléments `.Trash`, `.DS_Store` et `Library/Caches` sont exclus.

### Disque externe

Choisissez le disque dans la liste. Les disques sans identifiant unique sont refusés et listés dans le formulaire. Le disque est reconnu par son identifiant, pas par son nom : le renommer ne pose pas de problème.

### Partage réseau (SMB)

Renseignez le **serveur** (par exemple `nas.local`), le **partage**, l'**utilisateur**, le **mot de passe du partage** et, facultativement, un **dossier**. Si le partage est éjecté, Stelly le remonte seul au moment de sauvegarder. Utilisez **Tester la connexion** avant de créer la tâche.

### Stockage S3

Renseignez l'**adresse du service**, le **bucket**, un **dossier** facultatif, la **région** facultative, la **clé d'accès** et la **clé secrète**. **Tester la connexion** vérifie le tout.

L'option « Relire les données chaque mois » contrôle l'intégrité des données stockées, mais le fournisseur peut facturer les téléchargements correspondants.

### Se rattacher à une sauvegarde existante

**Sauvegarde existante…**, en bas de la barre latérale, ouvre un dépôt déjà créé (par exemple après un changement de Mac). Il faut le mot de passe d'origine.

## 4. La fiche de récupération

Chaque sauvegarde est chiffrée avec un mot de passe. Il est gardé dans le trousseau de ce Mac, mais **vous devez aussi l'exporter** : le bouton **Exporter la fiche (obligatoire)** produit un fichier texte contenant le mot de passe et la marche à suivre. Tant qu'il n'est pas exporté, le bouton « Sauvegarder » n'apparaît pas.

**Conservez la fiche hors de ce Mac** : gestionnaire de mots de passe, coffre, papier dans un endroit sûr. **Si vous perdez à la fois le trousseau et la fiche, vos sauvegardes sont définitivement irrécupérables.** Personne, pas même les auteurs de Stelly, ne peut les déchiffrer à votre place.

Le bouton **Fiche…** permet de l'exporter à nouveau. Les sauvegardes sont des dépôts restic ordinaires : avec la fiche, elles se restaurent en ligne de commande même sans Stelly.

## 5. Sauvegarder

### À la main

Sur la carte de la tâche, cliquez sur **Sauvegarder**. Le menu de la barre des menus propose aussi « Sauvegarder maintenant ». Le résultat apparaît dans le Journal.

### Automatiquement

Le bouton **Automatisation…** propose :

- **Sauvegarder dès que le disque est branché** ;
- un **horaire** : aucun, toutes les N heures, tous les jours ou toutes les semaines (avec le jour et l'heure) ;
- une **alerte** si aucune sauvegarde n'a réussi depuis un nombre de jours choisi.

Après une veille qui dépasse l'heure prévue, une seule sauvegarde part au réveil. Pour que tout fonctionne sans ouvrir la fenêtre, activez **Lancer à l'ouverture de session** dans le menu de la barre des menus.

Les sauvegardes automatiques exigent que l'accès au trousseau soit permanent (« Toujours autoriser »).

### Santé du disque

Pour un disque externe, la carte de la tâche affiche son système de fichiers, la vitesse d'écriture et d'éventuels avertissements. **Éjecter en sécurité** démonte le disque proprement. Ne débranchez pas un disque pendant une sauvegarde.

## 6. Restaurer

1. Ouvrez la page **Restaurer**.
2. Choisissez la **tâche**, puis la **version** (date et heure de la sauvegarde).
3. Parcourez les éléments sauvegardés. Cochez ce que vous voulez récupérer ; **Ouvrir** entre dans un dossier, **Retour** remonte.
4. Deux choix :
   - **Restaurer dans un dossier…** : les éléments sont déposés dans un dossier que vous désignez. C'est l'option la plus sûre.
   - **Remettre à l'emplacement d'origine…** : les éléments **remplacent** les fichiers actuels par la version choisie. Une confirmation (« Écraser ») est demandée. Action à manier avec soin.

**Prenez l'habitude de restaurer un fichier test de temps en temps** : c'est la seule façon de savoir que vos sauvegardes fonctionnent.

## 7. Le Journal

La page **Journal** liste chaque exécution : tâche, date, état (réussie, partielle, échouée, interrompue), déclencheur, fichiers nouveaux et modifiés, volume ajouté et messages d'erreur. Le filtre limite l'affichage par état. **Purger** efface des entrées du journal ; les sauvegardes elles-mêmes ne sont pas touchées, mais l'action est irréversible.

Une sauvegarde **partielle** ou **échouée** demande votre attention : lisez le message, corrigez la cause, puis relancez.

## 8. Notifications

Stelly vous prévient en cas de problème (échec, disque absent, sauvegarde trop ancienne). Si vous avez refusé les notifications, les problèmes n'apparaissent que dans l'application et sur l'icône de la barre des menus.

## 9. Supprimer une tâche

**Supprimer** retire la tâche de Stelly. Les sauvegardes restent à leur emplacement et le mot de passe reste dans le trousseau : vous pouvez les rouvrir plus tard avec « Sauvegarde existante… ».

## 10. Dépannage

| Symptôme | À faire |
|---|---|
| Bandeau « Accès complet au disque non accordé » | Ouvrir les Réglages, ajouter Stelly Backup dans Accès complet au disque. |
| Bandeau « Sauvegardes automatiques suspendues » | Cliquer sur « Autoriser… », puis « Toujours autoriser ». Redemandé après certaines mises à jour. |
| « Le disque n'est pas branché » | Brancher le disque concerné. |
| « Le serveur ne répond pas » (S3, SMB) | Vérifier le réseau, l'adresse et les identifiants avec « Tester la connexion ». |
| Sauvegarde « interrompue » | L'application a été quittée ou le Mac éteint en cours de route ; relancer. |
| Bouton « Sauvegarder » absent | Exporter d'abord la fiche de récupération. |

## 11. Responsabilité et limites

- Stelly Backup est un logiciel gratuit fourni sans garantie, y compris de bon fonctionnement, d'adéquation à un usage particulier ou d'absence de défaut.
- Une sauvegarde n'a de valeur que si elle est **vérifiée** : contrôlez le Journal et testez des restaurations.
- Une seule destination n'est pas une stratégie : appliquez la règle 3-2-1 (trois copies, deux supports, dont une hors site).
- La rétention supprime les anciennes versions : un fichier effacé depuis plus longtemps que l'historique conservé n'est plus récupérable.
- Les dossiers non accessibles (accès complet au disque absent), exclus ou verrouillés par une autre application peuvent être ignorés.
- Les coûts d'un stockage S3 (espace, requêtes, téléchargements) sont à votre charge.
- La perte du mot de passe du dépôt rend les sauvegardes irrécupérables.
- Le disque, le réseau et le fournisseur de stockage échappent au contrôle de Stelly.

En utilisant Stelly Backup, vous acceptez ces conditions.
