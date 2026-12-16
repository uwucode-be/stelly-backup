# Recette — livraison 1

## Avant
1. Créer le certificat « Stelly Dev » : Trousseaux d'accès → menu Trousseaux d'accès → Assistant de certification → Créer un certificat. Nom « Stelly Dev », identité « Racine auto-signée », type « Signature de code ».
2. `scripts/build-app.sh`, puis copier l'app affichée dans `~/Applications`.
3. Réglages Système → Confidentialité et sécurité → Accès complet au disque → ajouter Stelly Backup.

## Sur le disque « uGreen »
Utiliser d'abord un dossier de test, pas de vraies données.

- [ ] Créer une tâche ; exporter la fiche (le bouton « Sauvegarder » n'apparaît qu'après).
- [ ] Sauvegarder. Journal : « réussie », nombre de fichiers juste.
- [ ] Modifier un fichier, re-sauvegarder, restaurer l'ancienne version dans un dossier.
- [ ] Remettre un fichier à son emplacement d'origine.
- [ ] Fichier au nom accentué : restauré à l'identique.
- [ ] Débrancher le disque, « Sauvegarder » : message « Le disque n'est pas branché », rien créé dans `/Volumes`.
- [ ] Reconstruire et relancer l'app : aucune nouvelle demande du trousseau.
- [ ] Restaurer en ligne de commande avec la seule fiche.
- [ ] Quitter pendant une sauvegarde, relancer : « interrompue » au journal, aucun processus `restic` restant.
