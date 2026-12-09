# QSM — Prototype 1.6

Prototype de **QUINCAILLERIE STOCK MANAGER**, application Flutter destinée à Windows et Android.

## Modules intégrés

- Catalogue des produits : création, modification, recherche et archivage logique.
- Catégories : catégories initiales et ajout de catégories.
- Unités de mesure adaptées à la quincaillerie et au BTP.
- Référence SKU unique, code-barres facultatif, prix d'achat/vente, seuil minimum et description.
- Stock par emplacement avec entrées, sorties, transferts et historique filtrable.
- Fournisseurs et commandes d'achat avec réceptions partielles ou totales et création des entrées en stock correspondantes.
- Clients, devis et ventes, avec contrôle du stock à la validation de la vente.
- Caisse avec sessions, encaissements partiels et journal des espèces.
- Livraisons partielles ou complètes, suivi des prestataires et confirmation de réception.
- Chantiers avec affectations, consommations et retours de matériel.
- Factures fournisseurs avec suivi des règlements et du solde.
- Base SQLite locale créée automatiquement dans le dossier Documents de l'utilisateur.
- QSM met à niveau le schéma SQLite à la version 16 à l’ouverture. Les commandes et réceptions existantes restent dans les mêmes tables.
- Stocks avancés avec lots, séries, seuils par emplacement, inventaires et réceptions partielles de transferts.
- Comptes locaux, permissions par rôle et journal d’audit. Le propriétaire choisit ses identifiants au premier démarrage.
- Contacts client ou fournisseur, soldes initiaux et règlements, avec reprise des ventes et factures dans les relevés.
- Tableau de bord par période et emplacement, avec export des ventes CSV.
- Encaissement POS à la validation, paiements mixtes, retours clients et fournisseurs.
- Dépenses de caisse soumises aux seuils d’approbation définis dans Administration.

## Prérequis Windows

1. Installer Flutter SDK et l'ajouter au `PATH`.
2. Installer Git et Visual Studio 2022 avec la charge de travail **Développement Desktop en C++**.
3. Dans PowerShell, vérifier l'environnement :

   ```powershell
   flutter doctor
   ```

## Générer les plateformes et lancer

Depuis le dossier du projet :

```powershell
flutter create --platforms=windows,android --project-name qsm .
flutter pub get
flutter run -d windows
```

Pour Android, activer le débogage USB sur le téléphone puis :

```powershell
flutter devices
flutter run -d <identifiant_appareil>
```

Le fichier `scripts/start_windows.ps1` automatise la préparation et le lancement Windows.

## Données et limites connues du prototype

- Les comptes et les données sont locaux à chaque appareil. Ce prototype utilise SQLite sans synchronisation multi-appareils.
- Sur ce poste, la version d’essai Windows se lance avec `build/qsm-1.6/QSM.exe` et reprend une copie de la base d’essai 0.8.
- L'archivage masque un produit sans le supprimer physiquement.
- Les taux de taxe sont saisis par ligne. La caisse et les règlements fournisseurs utilisent deux décimales. QSM n’impose aucune devise.
- L'état du stock indique les emplacements où le solde atteint ou descend sous le seuil minimum du produit.
- Prototype de validation : effectuer des essais sur une copie des données avant tout usage commercial.

## Structure

```text
lib/
  data/       Base SQLite et accès aux données
  models/     Produits, mouvements et lignes de documents
  screens/    Catalogue et écrans des modules
  widgets/    Formulaires
```
