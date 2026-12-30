# Feuille de route d'exécution - Préparation base de démonstration et tests automatisés

**Date de création** : 30 décembre 2026  
**Version cible** : v1.14.0+28 (Bêta pilote)  
**Responsable** : À désigner

---

## 📋 Objectif

Préparer et exécuter les étapes critiques pour valider la candidature v1.14 avant diffusion aux pilotes :
1. Préparer une base de démonstration reproductible
2. Exécuter les tests automatisés sur l'état final du code
3. Compiler les retouches UI dans les builds Android et Windows
4. Exécuter les scénarios de recette R01-R13 sur appareils

---

## 🎯 Phase 1 : Préparation de l'environnement (1 jour)

### 1.1 Vérifier les prérequis

**Obligatoire avant de commencer :**

- [ ] Flutter SDK installé et configuré
  ```bash
  flutter doctor
  ```
  ✓ Résultat attendu : Pas d'erreur critique sur Windows et Android

- [ ] Android appareil connecté ou émulateur prêt
  ```bash
  flutter devices
  ```
  ✓ Résultat attendu : Au moins un appareil Android détecté

- [ ] Dépendences Flutter à jour
  ```bash
  cd QSM_Prototype
  flutter pub get
  ```
  ✓ Résultat attendu : Pas d'erreur de résolution de dépendances

- [ ] Environnement Windows prêt
  ```bash
  flutter doctor --verbose
  ```
  ✓ Résultat attendu : Visual Studio C++ Desktop validé

**Preuve de succès :** Capture d'écran de `flutter doctor` sans erreur critique

---

### 1.2 Créer un espace de travail propre

**Commandes à exécuter :**

```bash
# Depuis le dossier racine QSM
cd QSM_Prototype

# Nettoyer les builds précédents
flutter clean

# Récupérer les dépendances fraîches
flutter pub get

# Vérifier la version actuelle
grep -r "version:" pubspec.yaml
```

**Attendu :** Version `1.13.0+27` ou supérieure dans pubspec.yaml

**Preuve de succès :** Sortie propre de `flutter clean` et `flutter pub get`

---

## 📊 Phase 2 : Préparation de la base de démonstration (1 jour)

### 2.1 Vérifier les fichiers d'import existants

**Fichiers déjà disponibles dans `docs/recette_beta/` :**

- [ ] `produits_100_une_erreur.csv` - 100 produits avec erreur ligne 51
- [ ] `produits_100_valides.csv` - 100 produits corrigés
- [ ] `clients.csv` - Contacts clients
- [ ] `fournisseurs.csv` - Contacts fournisseurs
- [ ] `stock_initial.csv` - Stock initial

**Commande de vérification :**

```bash
cd docs/recette_beta
ls -lh *.csv
wc -l *.csv
```

**Attendu :** Chaque fichier existe et contient des données

**Preuve de succès :** Liste des fichiers avec nombre de lignes

---

### 2.2 Valider le contenu des fichiers CSV

**Vérifier le format des fichiers :**

```bash
# Vérifier les en-têtes
head -5 produits_100_valides.csv
head -5 clients.csv
head -5 fournisseurs.csv
head -5 stock_initial.csv
```

**Attendu :**
- Produits : Référence, Nom, Unité (obligatoires)
- Clients/Fournisseurs : Code, Nom (obligatoires)
- Stock : Référence, Emplacement, Quantité (obligatoires)

**Preuve de succès :** En-têtes conformes au cahier des charges

---

### 2.3 Créer un script de génération de base de démonstration

**Créer le fichier `scripts/generate_demo_base.dart` :**

```dart
// Script pour générer une base de démonstration cohérente
// À exécuter avec : dart run scripts/generate_demo_base.dart

import 'dart:io';
import 'package:path/path.dart' as p;

void main() {
  print('=== Génération base de démonstration QSM ===');
  
  // Vérifier que les fichiers CSV existent
  final csvDir = p.join('..', 'docs', 'recette_beta');
  final produitsFile = File(p.join(csvDir, 'produits_100_valides.csv'));
  final stockFile = File(p.join(csvDir, 'stock_initial.csv'));
  
  if (!produitsFile.existsSync()) {
    print('❌ Fichier produits manquant');
    exit(1);
  }
  
  if (!stockFile.existsSync()) {
    print('❌ Fichier stock manquant');
    exit(1);
  }
  
  print('✓ Fichiers CSV présents');
  print('✓ Prêt pour import dans QSM');
  
  // Calculer les totaux attendus
  final lignesProduits = produitsFile.readAsLinesSync().length - 1;
  final lignesStock = stockFile.readAsLinesSync().length - 1;
  
  print('=== Résumé de la base de démonstration ===');
  print('Produits à importer : $lignesProduits');
  print('Lignes de stock : $lignesStock');
  print('');
  print('Scénarios de test chiffrés préparés :');
  print('- Vente de 3 pièces → stock -3');
  print('- Réception 2 cartons de 20 → stock +40');
  print('- Crédit 100, règlement 40 → solde 60');
  print('- Retour 1 pièce → stock +1, remboursement = prix unitaire');
}
```

**Preuve de succès :** Script exécutable et affiche le résumé

---

### 2.4 Documenter les scénarios chiffrés attendus

**Créer le fichier `docs/recette_beta/SCENARIOS_CHIFFRES.md` :**

```markdown
# Scénarios chiffrés de test - Base de démonstration

## Données de référence

- Devise : XOF (à confirmer avec pilote)
- Prix unitaire de test : 150 XOF
- Conversion : 1 carton = 20 pièces

## Scénario R04 - Réception avec conversion

**Données :**
- Produit : REF001 (Visserie M6)
- Unité stock : pièce
- Conversion : 1 carton = 20 pièces
- Commande : 2 cartons

**Calcul attendu :**
- Quantité reçue : 2 cartons
- Entrée en stock : 2 × 20 = 40 pièces
- Stock avant : 0
- Stock après : 40

**Vérification :**
- [ ] Mouvement de réception enregistré
- [ ] Stock affiché : 40 pièces
- [ ] Historique montre +40

---

## Scénario R05 - Vente au comptant

**Données :**
- Stock avant : 40 pièces
- Prix vente : 150 XOF/pièce
- Quantité vendue : 3 pièces

**Calcul attendu :**
- Montant vente : 3 × 150 = 450 XOF
- Stock après : 40 - 3 = 37 pièces
- Encaissement : 450 XOF en espèces

**Vérification :**
- [ ] Facture générée avec montant 450 XOF
- [ ] Stock affiché : 37 pièces
- [ ] Caisse : +450 XOF espèces
- [ ] Historique vente : 3 pièces

---

## Scénario R06 - Crédit et règlement partiel

**Données :**
- Client : CLI001
- Vente crédit : 100 XOF
- Règlement partiel : 40 XOF

**Calcul attendu :**
- Solde après vente : 100 XOF dû
- Solde après règlement : 100 - 40 = 60 XOF dû
- Encaissement : 40 XOF (UN SEUL encaissement)
- Pas de nouvelle vente créée

**Vérification :**
- [ ] Client CLI001 : solde 60 XOF
- [ ] Historique : 1 vente de 100, 1 encaissement de 40
- [ ] Pas de double comptage

---

## Scénario R07 - Retour avec remboursement

**Données :**
- Vente d'origine : 3 pièces à 150 XOF
- Retour : 1 pièce
- Remboursement : intégral

**Calcul attendu :**
- Quantité retournée : 1 pièce
- Remboursement : 1 × 150 = 150 XOF
- Stock après retour : 37 + 1 = 38 pièces
- Espèces nettes : 450 - 150 = 300 XOF

**Vérification :**
- [ ] Avoir généré avec montant 150 XOF
- [ ] Stock affiché : 38 pièces
- [ ] Remboursement enregistré
- [ ] Retour lié à la vente d'origine

---

## Scénario R08 - Clôture de caisse

**Données :**
- Fonds initial : 1000 XOF
- Ventes : 450 XOF
- Remboursements : 150 XOF
- Espèces comptées : 1300 XOF

**Calcul attendu :**
- Espèces attendues : 1000 + 450 - 150 = 1300 XOF
- Écart : 1300 - 1300 = 0 XOF

**Vérification :**
- [ ] Clôture affiche attendues : 1300 XOF
- [ ] Clôture affiche comptées : 1300 XOF
- [ ] Écart affiché : 0 XOF
- [ ] Session clôturée avec succès
```

**Preuve de succès :** Document créé avec tous les scénarios

---

## 🧪 Phase 3 : Exécution des tests automatisés (1 jour)

### 3.1 Lancer la suite complète de tests

**Commande à exécuter depuis `QSM_Prototype` :**

```bash
cd QSM_Prototype

# Exécuter tous les tests métier
flutter test test/ --reporter expanded

# Sauvegarder le résultat
flutter test test/ > ../output/test_results_$(date +%Y%m%d).log 2>&1
```

**Attendu :**
- Code de sortie : 0
- Tous les tests métier réussis
- Pas d'échec critique

**Preuve de succès :** Fichier de log avec tous les tests en succès

---

### 3.2 Exécuter les tests ciblés pour la recette

**Tests spécifiques à exécuter :**

```bash
# Tests d'import (R02)
flutter test test/beta_import_fixture_test.dart

# Tests catalogue (R02-R03)
flutter test test/catalogue_sqlite_test.dart

# Tests opérations métier (R04-R08)
flutter test test/operations_16_test.dart

# Tests modules (R09-R10)
flutter test test/modules_sqlite_test.dart

# Tests UI (R13)
flutter test test/ui_foundations_test.dart
```

**Attendu :** Chaque suite réussit individuellement

**Preuve de succès :** Rapport de tests par catégorie

---

### 3.3 Analyser les résultats et documenter

**Créer le fichier `output/TESTS_AUTOMATISES_RAPPORT.md` :**

```markdown
# Rapport des tests automatisés - [Date]

## Exécution

- Date : [Date et heure]
- Version : [Version depuis pubspec.yaml]
- Plateforme : Windows (environnement de développement)
- Commande : `flutter test test/`

## Résultats globaux

- Tests exécutés : [Nombre]
- Tests réussis : [Nombre]
- Tests échoués : [Nombre]
- Code de sortie : [0 ou autre]

## Détail par suite

| Suite | Statut | Tests réussis | Tests échoués |
|-------|--------|---------------|---------------|
| beta_import_fixture_test.dart | ✓/✗ | | |
| catalogue_sqlite_test.dart | ✓/✗ | | |
| operations_16_test.dart | ✓/✗ | | |
| modules_sqlite_test.dart | ✓/✗ | | |
| ui_foundations_test.dart | ✓/✗ | | |

## Couverture des scénarios de recette

| Scénario | Couvert par tests automatisés | Statut |
|----------|------------------------------|--------|
| R01 - Installation | Non | À tester sur appareil |
| R02 - Import | Oui (beta_import_fixture_test.dart) | |
| R03 - Stock initial | Oui (catalogue_sqlite_test.dart) | |
| R04 - Réception | Oui (operations_16_test.dart) | |
| R05 - Vente | Oui (operations_16_test.dart) | |
| R06 - Crédit | Partiel (à vérifier) | |
| R07 - Retour | Oui (operations_16_test.dart) | |
| R08 - Caisse | Oui (operations_16_test.dart) | |
| R09 - Documents | Oui (modules_sqlite_test.dart) | |
| R10 - Journée | Oui (modules_sqlite_test.dart) | |
| R11 - Restauration | Non | À tester sur appareil |
| R12 - Persistance | Non | À tester sur appareil |
| R13 - Vente autonome | Non | À tester avec commerçant |

## Anomalies détectées

- [Lister les échecs ou warnings]

## Actions requises

- [ ] Corriger les échecs si présents
- [ ] Relancer les tests après corrections
- [ ] Passer aux tests sur appareil
```

**Preuve de succès :** Rapport complet et à jour

---

## 🔨 Phase 4 : Compilation des builds (1 jour)

### 4.1 Intégrer les retouches UI

**Retouches à vérifier dans le code :**

1. **Message liste de ventes vide**
   - Fichier : À identifier dans `lib/screens/`
   - Modification : Libellé plus clair

2. **Défilement onglets Achats**
   - Fichier : À identifier dans `lib/screens/`
   - Modification : Correction du scroll

**Commande de recherche :**

```bash
cd QSM_Prototype/lib
grep -r "liste.*vide" screens/
grep -r "onglets.*Achats" screens/
```

**Action :**
- [ ] Localiser les fichiers concernés
- [ ] Vérifier que les corrections sont présentes
- [ ] Sinon, appliquer les corrections

---

### 4.2 Compiler le build Android

**Commandes :**

```bash
cd QSM_Prototype

# Build Android debug
flutter build apk --debug

# Renommer avec version
cp build/app/outputs/flutter-apk/app-debug.apk \
   ../output/QSM_1_14_0_Android_debug.apk

# Vérifier la taille
ls -lh ../output/QSM_1_14_0_Android_debug.apk
```

**Attendu :**
- APK généré sans erreur
- Taille raisonnable (< 50 Mo)
- Version dans le nom du fichier

**Preuve de succès :** Fichier APK présent dans `output/`

---

### 4.3 Compiler le build Windows

**Commandes :**

```bash
cd QSM_Prototype

# Build Windows release
flutter build windows --release

# Renommer avec version
cp build/windows/x64/runner/Release/qsm.exe \
   ../output/QSM_1_14_0_Windows_release.exe

# Vérifier la taille
ls -lh ../output/QSM_1_14_0_Windows_release.exe
```

**Attendu :**
- EXE généré sans erreur
- Exécutable fonctionnel
- Version dans le nom du fichier

**Preuve de succès :** Fichier EXE présent dans `output/`

---

### 4.4 Documenter les builds

**Créer le fichier `output/BUILDS_1_14_0.md` :**

```markdown
# Builds générés - Version 1.14.0

## Android

- Fichier : QSM_1_14_0_Android_debug.apk
- Taille : [Taille en Mo]
- Date de génération : [Date]
- Type : Debug
- Retouches UI intégrées : Oui/Non

## Windows

- Fichier : QSM_1_14_0_Windows_release.exe
- Taille : [Taille en Mo]
- Date de génération : [Date]
- Type : Release
- Retouches UI intégrées : Oui/Non

## Installation Android

1. Transférer l'APK sur l'appareil
2. Activer l'installation depuis sources inconnues
3. Installer l'APK
4. Lancer QSM

## Installation Windows

1. Copier l'EXE sur le poste cible
2. Exécuter qsm.exe
3. Suivre l'assistant de premier démarrage

## Notes

- [Ajouter toute note importante sur l'installation]
```

**Preuve de succès :** Document de builds créé

---

## 📱 Phase 5 : Tests sur appareil Android (2 jours)

### 5.1 Installation et démarrage (R01)

**Procédure :**

1. Transférer `QSM_1_14_0_Android_debug.apk` sur le Samsung SM-A145P
2. Installer l'APK
3. Lancer l'application
4. Compléter la configuration initiale

**Vérifications :**
- [ ] Application installée sans erreur
- [ ] Premier démarrage fonctionnel
- [ ] Configuration commerce possible
- [ ] ProfilCommerce sélectionné par défaut
- [ ] Redémarrage → profil retrouvé

**Documenter dans `docs/recette_beta/RECETTE_DEMARRAGE.md` :**
- Version : 1.14.0+28
- Appareil : Samsung SM-A145P
- Date : [Date]
- Opérateur : [Nom]

---

### 5.2 Import des produits (R02)

**Procédure :**

1. Copier `produits_100_une_erreur.csv` sur l'appareil
2. Dans QSM : Administration → Importer des données
3. Sélectionner "Produits"
4. Choisir le fichier
5. Cliquer sur "Vérifier le fichier"
6. Observer l'erreur ligne 51
7. Annuler
8. Copier `produits_100_valides.csv`
9. Répéter l'import
10. Valider l'import

**Vérifications :**
- [ ] Erreur ligne 51 détectée avec le premier fichier
- [ ] Aperçu affiche 100 lignes
- [ ] Import validé avec le fichier corrigé
- [ ] 100 produits présents dans le catalogue
- [ ] Aucun doublon

**Documenter :**
- Résultat attendu : Erreur signalée, puis import réussi
- Résultat constaté : [Ce qui s'est passé]
- Statut : ✓/✗

---

### 5.3 Import du stock initial (R03)

**Procédure :**

1. Copier `stock_initial.csv` sur l'appareil
2. Dans QSM : Administration → Importer des données
3. Sélectionner "Stock initial"
4. Choisir le fichier
5. Vérifier et valider

**Vérifications :**
- [ ] Stock importé conformément au fichier
- [ ] Quantités correctes par emplacement
- [ ] Aucun mouvement indésirable créé

**Documenter :**
- Résultat attendu : Stock conforme au fichier
- Résultat constaté : [Ce qui s'est passé]
- Statut : ✓/✗

---

### 5.4 Réception avec conversion (R04)

**Procédure :**

1. Créer un produit avec conversion (1 carton = 20 pièces)
2. Créer une commande fournisseur
3. Réceptionner 2 cartons
4. Vérifier le stock

**Vérifications selon scénario chiffré :**
- [ ] Stock avant : 0
- [ ] Réception : 2 cartons
- [ ] Stock après : 40 pièces
- [ ] Historique montre +40
- [ ] Mouvement de réception enregistré

**Documenter :**
- Résultat attendu : 40 pièces en stock
- Résultat constaté : [Quantité réelle]
- Statut : ✓/✗

---

### 5.5 Vente au comptant (R05)

**Procédure :**

1. Aller dans "Vendre"
2. Ajouter 3 pièces du produit test
3. Valider la vente
4. Vérifier le stock et la caisse

**Vérifications selon scénario chiffré :**
- [ ] Montant : 450 XOF
- [ ] Stock avant : 40
- [ ] Stock après : 37
- [ ] Encaissement : 450 XOF
- [ ] Facture générée

**Documenter :**
- Résultat attendu : Stock 37, encaissement 450
- Résultat constaté : [Valeurs réelles]
- Statut : ✓/✗

---

### 5.6 Crédit et règlement partiel (R06)

**Procédure :**

1. Créer un client
2. Effectuer une vente à crédit de 100 XOF
3. Enregistrer un règlement partiel de 40 XOF
4. Vérifier le solde et l'historique

**Vérifications selon scénario chiffré :**
- [ ] Solde après vente : 100 XOF
- [ ] Solde après règlement : 60 XOF
- [ ] Historique : 1 vente, 1 encaissement
- [ ] Pas de double comptage

**Documenter :**
- Résultat attendu : Solde 60, 1 encaissement
- Résultat constaté : [Valeurs réelles]
- Statut : ✓/✗

---

### 5.7 Retour avec remboursement (R07)

**Procédure :**

1. Ouvrir la vente de 3 pièces
2. Créer un retour de 1 pièce
3. Valider le remboursement
4. Vérifier le stock

**Vérifications selon scénario chiffré :**
- [ ] Quantité retournée : 1 pièce
- [ ] Remboursement : 150 XOF
- [ ] Stock après : 38 pièces
- [ ] Avoir généré
- [ ] Retour lié à la vente d'origine

**Documenter :**
- Résultat attendu : Stock 38, remboursement 150
- Résultat constaté : [Valeurs réelles]
- Statut : ✓/✗

---

### 5.8 Clôture de caisse (R08)

**Procédure :**

1. Ouvrir une session de caisse avec fonds initial 1000 XOF
2. Effectuer les opérations précédentes
3. Clôturer la session
4. Compter les espèces : 1300 XOF

**Vérifications selon scénario chiffré :**
- [ ] Espèces attendues : 1300 XOF
- [ ] Espèces comptées : 1300 XOF
- [ ] Écart : 0 XOF
- [ ] Session clôturée

**Documenter :**
- Résultat attendu : Écart 0
- Résultat constaté : [Écart réel]
- Statut : ✓/✗

---

### 5.9 Documents PDF (R09)

**Procédure :**

1. Ouvrir la vente validée
2. Générer la facture PDF
3. Ouvrir le PDF
4. Vérifier le contenu

**Vérifications :**
- [ ] Numéro de facture présent
- [ ] Date présente
- [ ] Identité commerciale présente
- [ ] Montants corrects
- [ ] Lisibilité sur écran
- [ ] Possibilité de partager

**Documenter :**
- Résultat attendu : PDF complet et lisible
- Résultat constaté : [Observations]
- Statut : ✓/✗

---

### 5.10 Synthèse journalière (R10)

**Procédure :**

1. Aller dans "Voir ma journée"
2. Vérifier les totaux

**Vérifications :**
- [ ] Ventes distinctes des encaissements
- [ ] Remboursements visibles
- [ ] Dépenses comptées
- [ ] Totaux cohérents

**Documenter :**
- Résultat attendu : Distinction claire des flux
- Résultat constaté : [Observations]
- Statut : ✓/✗

---

### 5.11 Sauvegarde et restauration (R11)

**Procédure :**

1. Administration → Sauvegardes locales
2. Créer une sauvegarde
3. Noter la phrase secrète
4. Désinstaller QSM
5. Réinstaller QSM
6. Restaurer la sauvegarde
7. Vérifier les données

**Vérifications :**
- [ ] Fichier .qsmbackup créé
- [ ] Phrase secrète demandée
- [ ] Restauration réussie
- [ ] Produits retrouvés
- [ ] Stock retrouvé
- [ ] Opérations retrouvées

**Documenter :**
- Résultat attendu : Données identiques après restauration
- Résultat constaté : [Observations]
- Statut : ✓/✗

---

### 5.12 Persistance au redémarrage (R12)

**Procédure :**

1. Créer quelques opérations
2. Fermer QSM
3. Rouvrir QSM
4. Vérifier les données

**Vérifications :**
- [ ] Opérations présentes
- [ ] Stock correct
- [ ] Profil retrouvé

**Documenter :**
- Résultat attendu : Données persistantes
- Résultat constaté : [Observations]
- Statut : ✓/✗

---

### 5.13 Vente autonome par commerçant (R13)

**Procédure :**

1. Donner le guide à un commerçant
2. Lui demander de réaliser une vente
3. Observer sans intervenir
4. Noter les difficultés

**Vérifications :**
- [ ] Vente réalisée en autonomie
- [ ] Difficultés notées
- [ ] Suggestions d'amélioration

**Documenter :**
- Résultat attendu : Vente réussie
- Résultat constaté : [Observations]
- Difficultés : [Liste]
- Statut : ✓/✗

---

## 💻 Phase 6 : Tests sur Windows (2 jours)

### 6.1 Installation et démarrage (R01)

**Procédure :**

1. Copier `QSM_1_14_0_Windows_release.exe` sur un PC Windows
2. Exécuter l'installateur
3. Lancer QSM
4. Compléter la configuration initiale

**Vérifications :**
- [ ] Installation sans erreur
- [ ] Premier démarrage fonctionnel
- [ ] Configuration commerce possible
- [ ] Redémarrage → profil retrouvé

**Documenter dans un fichier `docs/recette_beta/RECETTE_WINDOWS.md`**

---

### 6.2 Répéter R02 à R12 sur Windows

**Même procédure qu'Android, adaptée à Windows :**

- [ ] R02 - Import produits
- [ ] R03 - Import stock
- [ ] R04 - Réception conversion
- [ ] R05 - Vente comptant
- [ ] R06 - Crédit règlement
- [ ] R07 - Retour remboursement
- [ ] R08 - Clôture caisse
- [ ] R09 - Documents PDF
- [ ] R10 - Synthèse journée
- [ ] R11 - Sauvegarde restauration
- [ ] R12 - Persistance

**Spécificités Windows :**
- [ ] Impression fonctionnelle
- [ ] Partertage par email
- [ ] Menus et raccourcis clavier

---

## 📝 Phase 7 : Documentation et validation (1 jour)

### 7.1 Consolider les résultats

**Mettre à jour `docs/recette_beta/RECETTE_DEMARRAGE.md` :**

```markdown
## Résultats de la recette

| Test | Android | Windows | Observations |
|------|---------|---------|--------------|
| R01 | ✓/✗ | ✓/✗ | |
| R02 | ✓/✗ | ✓/✗ | |
| R03 | ✓/✗ | ✓/✗ | |
| R04 | ✓/✗ | ✓/✗ | |
| R05 | ✓/✗ | ✓/✗ | |
| R06 | ✓/✗ | ✓/✗ | |
| R07 | ✓/✗ | ✓/✗ | |
| R08 | ✓/✗ | ✓/✗ | |
| R09 | ✓/✗ | ✓/✗ | |
| R10 | ✓/✗ | ✓/✗ | |
| R11 | ✓/✗ | ✓/✗ | |
| R12 | ✓/✗ | ✓/✗ | |
| R13 | ✓/✗ | N/A | |

## Écarts constatés

- [Lister les écarts entre attendu et constaté]

## Anomalies bloquantes

- [Lister les blocages P0]

## Anomalies non bloquantes

- [Lister les défauts P1]

## Décision

- [ ] Diffusion autorisée
- [ ] Corrections requises avant diffusion
- [ ] Nouvelle recette nécessaire

Signature du responsable : ___________________
Date : _____________
```

---

### 7.2 Mettre à jour le rapport de projet

**Modifier `docs/RAPPORT_COMPLET_PROJET_QSM.md` :**

- Mettre à jour la date
- Mettre à jour la version
- Consigner les résultats de recette
- Mettre à jour les risques

---

### 7.3 Obtenir les signatures

**Documents à faire signer :**

1. **Décision architecture API** (`docs/DECISION_ARCHITECTURE_API.md`)
   - Signature du responsable technique

2. **Fiche de recette** (`docs/recette_beta/RECETTE_DEMARRAGE.md`)
   - Signature du propriétaire pilote

---

## ✅ Critères de succès de la feuille de route

La feuille de route est considérée réussie lorsque :

- [ ] Tous les tests automatisés passent (code de sortie 0)
- [ ] Les builds Android et Windows sont générés avec les retouches UI
- [ ] R01 à R12 réussissent sur Android
- [ ] R01 à R12 réussissent sur Windows
- [ ] Aucun écart inexpliqué de stock ou de caisse
- [ ] La restauration est démontrée sur chaque plateforme
- [ ] Les documents PDF sont lisibles
- [ ] La fiche de recette est complétée
- [ ] Les signatures sont obtenues

---

## 📅 Planning estimé

| Phase | Durée | Dépendances |
|-------|-------|-------------|
| Phase 1 - Environnement | 1 jour | Aucune |
| Phase 2 - Base démo | 1 jour | Phase 1 |
| Phase 3 - Tests auto | 1 jour | Phase 2 |
| Phase 4 - Compilation | 1 jour | Phase 3 |
| Phase 5 - Tests Android | 2 jours | Phase 4 |
| Phase 6 - Tests Windows | 2 jours | Phase 4 |
| Phase 7 - Documentation | 1 jour | Phase 5, 6 |
| **Total** | **9 jours** | |

---

## 🚨 Points d'arrêt

**Arrêter et corriger si :**

- Un test automatisé échoue de manière bloquante
- Un build échoue
- Un scénario de recette échoue avec écart inexpliqué
- La restauration échoue
- Une perte de données est détectée

**Continuer avec réserves si :**

- Un scénario échoue mais l'écart est expliqué et acceptable
- Un défaut UI mineur est détecté (P1)
- Une amélioration est suggérée (évolution)

---

## 📞 Support et ressources

**Documentation de référence :**
- [Cahier des charges bêta Commerce](../CAHIER_DES_CHARGES_BETA_COMMERCE.md)
- [Architecture UI Flutter](../QSM_Prototype/docs/architecture_ui_flutter.md)
- [Guide de démarrage](recette_beta/GUIDE_DEMARRAGE.md)

**Fichiers de données :**
- `docs/recette_beta/produits_100_valides.csv`
- `docs/recette_beta/produits_100_une_erreur.csv`
- `docs/recette_beta/stock_initial.csv`
- `docs/recette_beta/clients.csv`
- `docs/recette_beta/fournisseurs.csv`

**Scripts utiles :**
- `QSM_Prototype/scripts/start_windows.ps1`
- `QSM_Prototype/scripts/generate_demo_base.dart` (à créer)

---

## 🔄 Itérations

Si une phase échoue :

1. Documenter l'échec
2. Identifier la cause
3. Corriger
4. Relancer la phase
5. Mettre à jour la documentation

Ne pas passer à la phase suivante tant que la phase actuelle n'est pas validée ou que l'échec est explicitement accepté avec réserves.
