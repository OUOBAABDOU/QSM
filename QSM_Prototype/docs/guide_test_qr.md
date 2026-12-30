# Guide de test — Connexion par QR et validation par le propriétaire

Ce guide décrit comment tester le flux d’inscription par QR sur les téléphones Android (téléphone hôte et appareil distant).

## Prérequis

- Deux téléphones Android avec **QSM Prototype** installé (APK debug dans `build/app/outputs/flutter-apk/app-debug.apk`).
- Les deux téléphones doivent être sur le même réseau Wi-Fi (ou connectés via point d’accès du téléphone hôte).
- Un compte **propriétaire** configuré sur le téléphone hôte.

## Scénario 1 — Téléphone hôte (LAN)

### Étape 1 : Démarrer le téléphone hôte

1. Ouvrir QSM sur le téléphone hôte.
2. Aller dans **Administration → Téléphone hôte**.
3. Toucher **Démarrer le partage**.
4. Confirmer le nom du magasin (ex. « Magasin test »).
5. Le point d’accès Wi-Fi démarre (l’adresse s’affiche, ex. `https://192.168.43.1:8647`).

### Étape 2 : Générer une invitation QR

1. Sur le téléphone hôte, toucher **Inviter un appareil**.
2. Choisir le compte à associer (ex. « caissier »).
3. Le QR s’affiche.
4. **Note** : l’invitation est valable 15 minutes.

### Étape 3 : Appareil distant — Scan et demande

1. Sur le deuxième téléphone, ouvrir QSM.
2. À l’écran de connexion, toucher **« Rejoindre un magasin par QR »**.
3. Scanner le QR affiché par le téléphone hôte.
4. Saisir le nom de l’appareil (ex. « Caisse 2 »).
5. Toucher **Rejoindre**.
6. **Dialogue d’attente** : « En attente de validation par le propriétaire… ».

### Étape 4 : Validation par le propriétaire

1. Sur le téléphone hôte, revenir sur **Téléphone hôte**.
2. La section **« Connexions à valider »** affiche l’appareil en attente.
3. Toucher :
   - ✅ **Valider** pour autoriser la connexion.
   - ❌ **Refuser** pour rejeter.
4. Après validation, l’appareil distant passe automatiquement à l’écran principal.

### Étape 5 : Vérification

- L’appareil distant affiche le magasin et le stock de départ.
- Sur le téléphone hôte, **Administration → Appareils du magasin** montre l’appareil associé.

## Scénario 2 — Serveur backend (pilote)

### Étape 1 : Générer un QR côté serveur

1. Sur le PC hôte, lancer le backend FastAPI (`uvicorn app.main:app`).
2. Noter l’adresse IP locale (ex. `http://192.168.1.10:8000`).
3. Ouvrir QSM sur un téléphone avec accès au serveur.
4. Aller dans **Administration → Appareils du magasin**.
5. Toucher **Générer un code**.
6. Entrer l’adresse du serveur et le compte (ex. « caissier »).
7. Le QR `qsm://serveur` s’affiche.

### Étape 2 : Rejoindre par QR

1. Sur un autre téléphone, ouvrir **QSM connecté** (écran de vente pilote).
2. Toucher **« Rejoindre par QR »**.
3. Scanner le QR.
4. La session s’ouvre automatiquement (sans mot de passe).

### Étape 3 : Validation

- Le code est à usage unique : un second scan retourne une erreur.
- Le code expire après 15 minutes.

## Points de vigilance

- **Code QR expiré** : régénérer l’invitation (15 min max).
- **Propriétaire absent** : l’appareil distant reste en attente (max 3 min, puis erreur).
- **Réseau** : les deux téléphones doivent communiquer (Wi-Fi ou point d’accès hôte).
- **Compte inexistant** : l’invitation doit pointer vers un compte actif du magasin.

## Nettoyage après test

Pour réinitialiser un appareil :
- Désinstaller QSM ou effacer les données de l’application.
- Le code d’association reste utilisable pendant 15 min (après expiration, le propriétaire peut en générer un nouveau).
