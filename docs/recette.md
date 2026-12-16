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
- [ ] Ouvrir l'app après la mise à jour : autoriser le trousseau (bouton « Autoriser… »), puis « Toujours autoriser ».
- [ ] « Automatisation… » sur la tâche : cocher « au branchement », renommer « Rcette ».
- [ ] Éjecter et rebrancher : santé affichée, puis sauvegarde sans rien toucher ; noter la durée et toute demande macOS.
- [ ] Rebrancher aussitôt : santé seule, pas de nouvelle sauvegarde.
- [ ] Horaire « toutes les 1 h » ou heure proche : la sauvegarde part seule ; après une veille qui dépasse l'heure, une seule au réveil.
- [ ] Débrancher pendant une sauvegarde : notification, reprise au rebranchement.
- [ ] Activer « Lancer à l'ouverture de session », puis redémarrer le Mac (la relance après plantage ne vaut qu'à partir de là) : l'app est là ; `kill -9` : elle revient ; « Quitter » : elle ne revient pas.
- [ ] Restaurer : la liste des éléments cochés reste visible et se vide après restauration.
