# Recette — livraison 1

## Avant
1. Créer le certificat « Stelly Dev » : Trousseaux d'accès → menu Trousseaux d'accès → Assistant de certification → Créer un certificat. Nom « Stelly Dev », identité « Racine auto-signée », type « Signature de code ».
2. `scripts/build-app.sh`, puis copier l'app affichée dans `~/Applications`.
3. Réglages Système → Confidentialité et sécurité → Accès complet au disque → ajouter Stelly Backup.

## Sur le disque « uGreen »
Utiliser d'abord un dossier de test, pas de vraies données.

- [x] Créer une tâche ; exporter la fiche (le bouton « Sauvegarder » n'apparaît qu'après).
- [x] Sauvegarder. Journal : « réussie », nombre de fichiers juste.
- [x] Modifier un fichier, re-sauvegarder, restaurer l'ancienne version dans un dossier.
- [x] Remettre un fichier à son emplacement d'origine.
- [x] Fichier au nom accentué : restauré à l'identique.
- [x] Débrancher le disque, « Sauvegarder » : message « Le disque n'est pas branché », rien créé dans `/Volumes`.
- [x] Reconstruire et relancer l'app : le trousseau demande l'accès une fois (« Toujours autoriser »). Constaté le 2026-12-16 : attendu sans identifiant d'équipe Apple (cause probable).
- [x] Restaurer en ligne de commande avec la seule fiche.
- [x] Quitter pendant une sauvegarde, relancer : « interrompue » au journal, aucun processus `restic` restant.

## Résultat — 2026-12-16, disque « uGreen »
Tout passe. Constats : trousseau redemandé après mise à jour ; case d'un dossier coché invisible une fois dedans ; messages restic en anglais après une interruption ; une tâche ne peut pas être renommée.

# Recette — livraison 2 (disque « uGreen »)
- [x] Ouvrir l'app après la mise à jour : autoriser le trousseau (bouton « Autoriser… »), puis « Toujours autoriser ».
- [x] « Automatisation… » sur la tâche : cocher « au branchement », renommer « Rcette ».
- [x] Éjecter et rebrancher : santé affichée, puis sauvegarde sans rien toucher ; noter la durée et toute demande macOS.
- [x] Rebrancher aussitôt : santé seule, pas de nouvelle sauvegarde.
- [x] Horaire « toutes les 1 h » ou heure proche : la sauvegarde part seule ; après une veille qui dépasse l'heure, une seule au réveil.
- [ ] Débrancher pendant une sauvegarde : **non testé**, choix du 2026-12-16 (risque pour les autres données du disque).
- [x] Activer « Lancer à l'ouverture de session », puis redémarrer le Mac (la relance après plantage ne vaut qu'à partir de là) : l'app est là ; `kill -9` : elle revient ; « Quitter » : elle ne revient pas.
- [x] Restaurer : la liste des éléments cochés reste visible et se vide après restauration.

Avancement au 2026-12-16 : ouverture de session, relance après `kill -9` et « Quitter » définitif validés. Reste : débranchement en pleine sauvegarde (voir risque).
Constat : le bandeau « Autoriser… » doit dire « Toujours autoriser » et rester tant que l'accès n'est pas permanent.

**Recette close le 2026-12-16.**

## Défaut trouvé après la recette
Après une mise à jour de l'app, macOS refuse de la démarrer par l'inscription `SMAppService` (« Launch Constraint Violation », code 78), même après réinscription. Cause probable : signature auto-signée sans identifiant d'équipe. Ouverte à la main, l'app fonctionne. À corriger avant de compter sur le démarrage automatique.

**Corrigé le 2026-12-16 :** l'ouverture de session passe par `~/Library/LaunchAgents/local.stelly.backup.login.plist`. Vérifié : démarrage, relance après `kill -9`, démarrage d'une nouvelle version signée, « Quitter » définitif. Pas encore vérifié avec ce fichier : un redémarrage du Mac.

## Livraison 3, partie S3 (2026-12-16, serveur MinIO local)

- [x] Création d'une tâche S3 et sauvegarde manuelle.
- [x] Restauration depuis l'app : le fichier s'ouvre.
- [x] Serveur éteint : « Le serveur ne répond pas. » au bout de 60 s, inscrit au journal.
- [x] Restauration en ligne de commande avec la seule fiche.
- [x] Sauvegarde planifiée (serveur allumé, puis éteint). Défaut trouvé et corrigé : un deuxième échec ne réaffichait pas la bannière.
- [ ] Coupure pendant une sauvegarde.
- [x] Mise à jour de l'app : demande d'autorisation signalée par une bannière, sauvegarde possible après.

Non couvert sans fournisseur S3 : HTTPS, région, lenteur réseau, coût.

## Livraison 3, partie SMB (2026-12-16, NAS Syn-HappyHouse, partage « home »)

- [x] Partage éjecté : la sauvegarde manuelle le remonte seule.
- [x] Restauration depuis l'app.
- [x] Restauration en ligne de commande avec la seule fiche.
- [x] Sauvegarde planifiée.
- [x] NAS injoignable, partage resté monté (Wi-Fi coupé à l'heure prévue) : ni notification ni échec au journal, sauvegarde passée seule au retour du réseau (prévue 22:03, lancée 22:09). Défaut trouvé au premier essai et corrigé : échec « mot de passe refusé » alors que le NAS ne répondait pas.
- [ ] Coupure pendant une sauvegarde (testée avec restic seul, voir `essai-smb.md`, pas avec l'app).
- [ ] Demande de trousseau après mise à jour, pour le mot de passe SMB (non observée ; comportement vérifié côté S3).
