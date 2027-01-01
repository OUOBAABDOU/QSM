# QSM — Prototype 1.13

Prototype de **QUINCAILLERIE STOCK MANAGER**, application Flutter destinée à Windows et Android.

[Architecture UI Flutter et composants QSM](docs/architecture_ui_flutter.md)

[Téléphone hôte Android, association par QR et étiquettes Code 128](docs/telephone_hote_qsm.md)

## Modules intégrés

- Catalogue des produits : création, modification, recherche et archivage logique.
- Catégories : catégories initiales et ajout de catégories.
- Unités de mesure adaptées à la quincaillerie et au BTP.
- Référence SKU unique, code-barres facultatif, prix d'achat/vente, seuil minimum et description.
- Stock par emplacement avec entrées, sorties, transferts et historique filtrable.
- Fournisseurs et commandes d'achat avec réceptions partielles ou totales et création des entrées en stock correspondantes.
- Clients, devis et ventes directes, avec contrôle du stock à la validation.
- Vente rapide maquis avec photos des produits, quantités par unité ou caisse,
  additions de table, règlement direct et historique des factures.
- Consignes de contenants avec retours, remboursement, crédit client et déduction
  des soldes dus.
- Caisse avec sessions, paiements mixtes et partiels, mouvements d’espèces,
  dépenses, clôture et journal des encaissements.
- Livraisons partielles ou complètes, suivi des prestataires et confirmation de réception.
- Chantiers avec affectations, consommations et retours de matériel.
- Factures fournisseurs avec suivi des règlements et du solde.
- Base SQLite locale créée automatiquement dans le dossier Documents de l'utilisateur.
- QSM met à niveau le schéma SQLite à la version 42 à l’ouverture.
- Stocks avancés avec lots, séries, seuils par emplacement, inventaires et réceptions partielles de transferts.
- Comptes locaux, permissions par rôle et journal d’audit. Le propriétaire choisit ses identifiants au premier démarrage.
- Contacts client ou fournisseur, soldes initiaux et règlements, avec reprise des ventes et factures dans les relevés.
- Tableau de bord par période et emplacement, avec export des ventes CSV.
- Encaissement POS à la validation, paiements mixtes, retours clients et fournisseurs.
- Dépenses de caisse soumises aux seuils d’approbation définis dans Administration.
- Factures, reçus de paiement et avoirs numérotés, consultables et exportables en PDF.
- Sauvegarde chiffrée sur fichier, restauration locale et vérification du journal d’audit.
- Import de produits, de clients, de fournisseurs et du stock initial depuis Excel ou CSV.
- Conversions d’unités par produit dans les commandes, réceptions, devis, ventes et factures.
- Tarifs détail, gros et professionnel dans le catalogue, les devis, les ventes et les factures.
- Scan des codes-barres et QR par caméra sur Android dans le catalogue, les fiches produits, les devis et les ventes.
- Réservation de stock sur les ventes en brouillon, avec suivi du physique, du réservé et du disponible par emplacement.
- Synchronisation des ventes, paiements, crédits clients, achats et consignes
  entre l’hôte du magasin et les caisses connectées, avec file d’attente et
  journal de rapprochement.
- Devise configurée partagée par les prix, les formulaires financiers, les
  tableaux de bord et les documents commerciaux.

## Réserver du stock pour une vente

1. Dans **Ventes**, crée une vente en brouillon et choisis son emplacement. Pour une offre acceptée, convertis d’abord le devis en vente.
2. Ouvre le brouillon et choisis **Réserver le stock**. QSM réserve toutes les lignes si les quantités sont disponibles au même emplacement. Il applique les conversions d’unités et réserve les lots et numéros de série nécessaires.
3. Dans **Stocks → État du stock**, compare le **Physique**, le **Réservé** et le **Disponible**. Par exemple, une réservation de **4 sacs** sur **10 sacs** laisse **6 sacs** disponibles pour les autres opérations. Les alertes de seuil utilisent le disponible.
4. Choisis **Valider la vente** pour enregistrer la sortie des quantités réservées, ou **Libérer le stock** pour les remettre à disposition et garder la vente en brouillon.

Une sortie, un transfert, une affectation de chantier ou un ajustement négatif utilise le stock disponible. Si un écart d’inventaire touche des quantités réservées, libère les réservations concernées avant de valider le comptage.

## Scanner un code sur Android

1. Dans **Catalogue des produits**, utilise l’icône de scan dans le champ de recherche pour retrouver les produits dont le code correspond.
2. Pour associer un code à un produit, ouvre **Nouveau produit** ou **Modifier**, puis utilise l’icône de scan du champ **Code-barres**. Quand le code est affiché, enregistre la fiche.
3. Dans un nouveau devis ou une nouvelle vente, l’icône à côté du champ **Produit** sélectionne l’article pour cette ligne. Si plusieurs produits portent le même code, choisis l’article dans la liste.

Autorise la caméra à la première utilisation, puis place un seul code dans le cadre. La lecture est prévue hors ligne. Sur Windows, ou si la caméra est indisponible, utilise la saisie manuelle.

## Tarifs de vente

1. Dans **Catalogue des produits → Modifier**, renseigne le **Prix de vente** pour le détail. Tu peux aussi renseigner le **Prix de gros** et le **Prix professionnel**. Ces prix s’appliquent à une unité de stock.
2. Dans un nouveau devis ou une nouvelle vente, choisis **Tarif de vente**, puis le produit et l’unité. QSM propose le prix correspondant. Un tarif de gros de **500 XOF par pièce** donne **10 000 XOF par carton de 20**.
3. Saisis un prix si le tarif choisi est vide pour ce produit, ou modifie la proposition avant d’enregistrer. Le prix proposé est recalculé quand tu changes le tarif, le produit ou l’unité.

QSM conserve le tarif et les montants du devis quand tu le convertis en vente. La facture reprend le tarif choisi et les prix du document.

## Utiliser plusieurs unités pour un produit

1. Enregistre le produit avec son unité de stock, par exemple **pièce**. Rouvre sa fiche en modification, puis choisis **Conversions d’unités → Ajouter une conversion**.
2. Saisis le nom **carton** et une quantité de **20** en unité de stock. QSM comptabilise alors **20 pièces par carton**.
3. Dans un devis, une vente ou une commande d’achat, choisis **carton** et saisis la quantité et le prix d’un carton. Une réception de **2 cartons** ajoute **40 pièces**. Une vente validée de **1 carton** retire **20 pièces**.

Les réceptions partielles utilisent l’unité de la commande. Les devis, ventes et factures conservent la conversion et le prix saisis. Les inventaires, livraisons et retours utilisent l’unité de stock. L’unité de stock est verrouillée dès qu’une conversion, un document ou un mouvement l’utilise.

## Importer les données

1. Ouvre **Administration → Importer des données**, choisis le type de données, puis sélectionne un fichier `.xlsx` ou `.csv`. Pour Excel, choisis la feuille si le classeur en contient plusieurs.
2. Indique les colonnes à utiliser. La première ligne non vide contient les en-têtes. Garde les références et les codes-barres au format texte dans Excel pour conserver les zéros initiaux.
3. Choisis **Vérifier le fichier**. Vérifie l’aperçu et le nombre de lignes à enregistrer. En cas d’erreur, utilise le rapport pour corriger le fichier, puis ouvre-le de nouveau.
4. Choisis **Enregistrer l’import** et confirme. QSM vérifie de nouveau les données et enregistre les lignes dans une seule transaction. Le journal d’audit indique l’auteur, le fichier et les résultats.

| Type | Colonnes obligatoires | Colonnes facultatives |
| --- | --- | --- |
| Produits | Référence, Nom, Unité | Code-barres, Catégorie, Prix d’achat, Prix de vente, Prix de gros, Prix professionnel, Stock minimum, Description |
| Clients et fournisseurs | Code, Nom | Type de contact, Téléphone, E-mail, Adresse, Description |
| Stock initial | Référence, Emplacement, Quantité | |

Les références et codes sont uniques. Les catégories de produits sont créées lors de la confirmation si elles sont nouvelles. Pour le stock initial, importe d’abord les produits, puis indique le code ou le nom de l’emplacement. Les lignes à quantité nulle ne créent aucun mouvement. QSM signale les lignes positives pour un produit qui a déjà des mouvements à cet emplacement.

## Documents et sauvegardes

1. Dans **Administration → Identité commerciale**, saisis le nom de l’entreprise et la devise des documents. Le code proposé est **XOF**.
2. Dans **Ventes**, ouvre une vente validée puis choisis **Facture PDF**. Un retour donne accès à son avoir. Dans **Caisse**, ouvre un encaissement pour obtenir son reçu. Enregistre le PDF au dossier choisi et ouvre-le dans ton lecteur pour l’imprimer.
3. Dans **Administration → Sauvegardes locales**, choisis **Créer une sauvegarde** et conserve le fichier `.qsmbackup` et sa phrase secrète. Ce format prend en charge les sauvegardes jusqu’à 64 Mio.
4. **Restaurer une sauvegarde** remplace les données et les comptes de ce poste par le contenu du fichier. QSM conserve une copie chiffrée de la base précédente, accessible via **Exporter l’état précédent**, avec la phrase secrète utilisée lors de la restauration.
5. **Administration → Vérifier le journal** contrôle les empreintes et le chaînage des événements enregistrés sur ce poste.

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
- Sur ce poste, la version d’essai Windows se lance avec `flutter run -d windows` (ou `flutter build windows` puis `build/windows/x64/runner/Release/qsm.exe`).
- L'archivage masque un produit sans le supprimer physiquement.
- Les taux de taxe sont saisis par ligne. La caisse et les règlements fournisseurs utilisent deux décimales. QSM n’impose aucune devise.
- L’état du stock indique les emplacements où la quantité disponible atteint ou descend sous le seuil minimum du produit.
- Prototype de validation : effectuer des essais sur une copie des données avant tout usage commercial.

## Structure

```text
lib/
  core/       Thème, formats et réseau
  data/       Base SQLite, migrations et accès aux données
  documents/  Génération PDF des documents commerciaux
  features/   Tableaux de bord
  imports/    Import Excel/CSV
  models/     Produits, mouvements et lignes de documents
  reporting/  Exports et rapports
  screens/    Catalogue et écrans des modules
  widgets/    Formulaires et composants partagés
```
