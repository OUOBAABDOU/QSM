# Checklist de mise en service pilote QSM

Procédure technique pour passer du prototype au pilote en magasin. La recette
d’utilisation est dans [guide_pilote_qsm.md](guide_pilote_qsm.md) et la feuille
de route dans [feuille_de_route_qsm.md](feuille_de_route_qsm.md).

## 1. Serveur (PC hôte)

- [ ] Installer Python 3.11+ et PostgreSQL (ou utiliser `backend/compose.yaml`).
- [ ] Créer la base et l’utilisateur dédié, noter `DATABASE_URL`.
- [ ] `py -3.11 -m venv .venv` puis `pip install -e ".[test]"` dans `backend/`.
- [ ] `alembic upgrade head` — vérifier que les migrations `0006` (transferts,
      ajustements) et `0007` (codes d’association à usage unique) sont bien
      appliquées.
- [ ] `python -m app.seed proprietaire` puis créer les comptes serveur
      **magasinier** et **caissier**.
- [ ] Démarrer `uvicorn app.main:app` et vérifier `/health` (ou la route
      documentée dans `backend/README.md`).
- [ ] Noter l’adresse IP locale du PC et son empreinte TLS pour les appareils.

## 2. Applications

- [ ] `flutter pub get`, `flutter analyze --no-fatal-infos`, `flutter test`.
- [ ] Build pilote : `flutter build apk --debug --target-platform android-arm64
      --dart-define=QSM_TEST_INSTALL=true` (application **QSM Essai**), ou build
      release pour la mise en service réelle.
- [ ] Sur chaque téléphone : installation, mise à jour SQLite automatique au
      premier démarrage (v30 avec les livraisons partagées).

## 3. Association des appareils

- [ ] Une seule base locale « hôte » : exécuter **Nouveau magasin** sur le
      téléphone hôte avec l’adresse et l’empreinte du serveur.
- [ ] Associer chaque téléphone via **Administration → Appareils du magasin**
      (QR/code d’invitation), un compte serveur par appareil.
- [ ] Ouverture sans compte (téléphone hôte) : sur l’écran de connexion,
      **« Rejoindre un magasin par QR »** scanne l’invitation affichée par
      **Téléphone hôte → Inviter un appareil**. L’appareil s’associe, crée sa
      session et reprend le stock de départ automatiquement.
- [ ] Pilote serveur : **Appareils du magasin → Générer un code** affiche un
      QR `qsm://serveur` ; sur l’écran de vente connecté, **« Rejoindre par
      QR »** ouvre la session du compte sans mot de passe (code à usage
      unique, 15 min).
- [ ] Publier les caisses (**Stocks → Appareils → caisses**) puis attribuer le
      stock hors ligne (**attributions**) à chaque caisse avant la première
      vente hors ligne.
- [ ] Vérifier le stock de départ sur chaque appareil après synchronisation.

## 4. Recette de synchronisation

- [ ] Vente + encaissement sur un téléphone → visible sur l’autre après sync.
- [ ] Réception achat, transfert, ajustement d’inventaire, livraison → même
      vérification (les livraisons partagent désormais le document de vente).
- [ ] Coupure réseau : vendre hors ligne dans le quota attribué, rétablir le
      lien, vérifier la reprise automatique et l’absence de doublon.
- [ ] Dépassement de quota : la vente doit être refusée avec le motif
      « quota de caisse insuffisant ».
- [ ] Conflit volontaire (même identifiant, contenu différent) → vérifier le
      journal **Administration → Synchronisation du magasin** et la décision.
- [ ] Deux téléphones simultanés : encaissements et stocks restent cohérents.

## 5. Exploitation

- [ ] Sauvegarde chiffrée `.qsmbackup` sur chaque téléphone, copie hors
      appareil, phrase secrète conservée à part.
- [ ] Sauvegarde PostgreSQL planifiée sur le PC (pg_dump quotidien).
- [ ] Procédure de restauration testée une fois avant le démarrage réel.
- [ ] Nommer un responsable des conflits et former caissier/magasinier/livreur.

## 6. Retour arrière

- [ ] Avant le pilote : ne pas migrer les bases de production existantes sans
      sauvegarde vérifiée.
- [ ] En cas de blocage : suspendre les appareils (**Appareils du magasin**),
      conserver les opérations en attente, traiter les conflits, puis
      réassocier. La base serveur est additive : `alembic downgrade` uniquement
      après sauvegarde et accord explicite.

## Points de vigilance connus

- Les opérations `PENDING`/`REVIEW` ne doivent jamais être supprimées à la main :
  utiliser **Relancer le même envoi** ou la décision de conflit.
- Une livraison partagée suppose que la vente d’origine a été validée et
  partagée ; sinon l’opération reste en `REVIEW`.
- Le rôle **Caissier** peut désormais gérer les livraisons
  (`deliveries.manage`) pour permettre le partage ; ajuster les rôles dans
  l’administration si ce n’est pas souhaité.
