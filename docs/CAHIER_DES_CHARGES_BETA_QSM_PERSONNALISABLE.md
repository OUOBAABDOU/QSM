# QSM - Cahier des charges de la bêta personnalisable
Version 1.0 de travail | Référence de réalisation et de recette

## 1. Résultat recherché
Livrer rapidement une application de gestion de stock utilisable au comptoir par un commerçant. Il choisit une activité, adapte les paramètres proposés ou saisit les siens, valide, puis réalise ses opérations courantes. Le produit doit être suffisamment clair, fiable et agréable pour un essai avec 2 à 3 commerçants.

Le dépôt QSM contient déjà une application Flutter Android et Windows, une base SQLite et un pilote serveur. Commencer par vérifier les parcours existants. Réutiliser les fonctions opérationnelles et développer les écarts de cette bêta.

## 2. Périmètre de la première livraison
- Un commerce, un poste principal et un stock principal par installation. Android et Windows sont testés séparément selon les appareils annoncés.
- Configuration initiale et modification ultérieure par un administrateur autorisé.
- Catalogue, catégories, unités, conversions, seuils et champs descriptifs simples.
- Entrées, sorties, inventaire, achats et réceptions, ventes, crédit client, retours, caisse et reçus PDF.
- Résumé de journée, historique, sauvegarde chiffrée et restauration de test.
- Fonctionnement local sans réseau pour les parcours annoncés. Les données restent sur le poste choisi.

## 3. Limites de la bêta
Reporter la synchronisation simultanée entre appareils, le multi-dépôt, les variantes avec stock séparé, les lots et séries avancés, les paiements intégrés, la comptabilité complète, la production, le Web et iOS. Les fonctions déjà présentes dans QSM sont conservées selon les droits et le mode avancé. Toute fonction annoncée doit être réceptionnée.

---PAGE---
## 4. Parcours de configuration
### Premier démarrage
1. Le propriétaire saisit le nom du commerce, la langue et la devise. Il peut ajouter ses coordonnées et un logo.
2. Il choisit Quincaillerie, un second profil retenu au cadrage ou « Autre activité ».
3. QSM propose catégories, unités, champs descriptifs et options disponibles. Le propriétaire garde, modifie ou ajoute ses valeurs.
4. Il consulte le résumé des changements puis appuie sur « Valider ma configuration ». QSM contrôle les données et enregistre l’ensemble.
5. L’accueil présente les actions courantes. Les paramètres sont retrouvés après redémarrage.

### Modifier plus tard
Depuis Paramètres > Configuration de l’activité, l’administrateur prépare un brouillon. Il peut annuler sans effet ou prévisualiser puis valider. Un changement de profil propose des ajouts et conserve les personnalisations existantes. Aucune donnée historique n’est supprimée.

### Exemple
Une quincaillerie garde Outils et Visserie, ajoute Peinture et définit pour un produit 1 bidon = 5 litres. Après validation, une réception de 2 bidons ajoute 10 litres. Un autre commerçant peut choisir « Autre activité » et saisir ses catégories et unités.

---PAGE---
## 5. Paramètres et contrôles
### Identité et profil
Nom du commerce, langue, devise, coordonnées et logo facultatifs. Le profil est un modèle de départ. Le changement de devise est bloqué après une opération validée dans la bêta.

### Catalogue
Catégories et unités sont ajoutables et renommables. Détecter les doublons après normalisation des espaces et de la casse. Une référence produit est unique. Une catégorie utilisée peut être archivée avec conservation des liens historiques.

Définir l’unité de stock par produit. Une conversion d’achat ou de vente précise le facteur positif vers l’unité de stock. Les facteurs peuvent varier par produit. Les mouvements passés conservent leur quantité convertie et leur facteur d’origine.

Le seuil minimum déclenche une alerte de stock faible. Les champs descriptifs facultatifs acceptés en bêta sont texte et nombre, avec libellé et état actif. Ils apparaissent sur la fiche produit. Leur archivage conserve les anciennes valeurs.

### Modules et droits
Le mode simple affiche les actions principales. Le mode avancé expose les options disponibles selon les droits. Masquer un menu ne retire pas les contrôles d’accès et ne désactive pas les mouvements indispensables au stock.

### Validation
Refuser un nom vide, un doublon, un facteur nul ou négatif et une unité manquante. Afficher l’erreur près du champ. En cas d’échec, conserver la configuration active et les saisies du brouillon.

---PAGE---
## 6. Opérations commerciales
### Stock et inventaire
Afficher quantité, unité, seuil et historique par produit. Une entrée ou sortie manuelle exige un motif et un opérateur. Refuser une sortie supérieure au disponible en mode simple. Une correction crée un mouvement compensatoire.

L’inventaire compare quantité théorique et comptage physique. Un utilisateur autorisé approuve l’écart. Signaler les mouvements survenus pendant le comptage avant de valider l’ajustement.

### Achats
Créer un fournisseur et une commande. Réceptionner partiellement ou totalement. Seules les quantités reçues augmentent le stock. Une nouvelle tentative de validation ne crée pas une seconde réception.

### Ventes et crédit
Rechercher un article, saisir la quantité, vérifier le total puis valider. La vente diminue le stock une seule fois. Une vente à crédit exige un client. Un règlement ultérieur réduit la dette et crée un encaissement à sa date.

### Caisse, retours et justificatifs
Ouvrir et clôturer la caisse avec fonds initial, flux espèces et écart compté. Un retour référence la vente et contrôle le reste retournable. Enregistrer remboursement et remise en stock selon l’état réel. Produire un reçu ou une facture PDF avec références et montants.

---PAGE---
## 7. Interface et qualité attendue
### Écrans prioritaires
- Accueil : Vendre, Ajouter un produit, Approvisionner, Voir ma journée. Alertes lisibles selon les droits.
- Configuration : choix du profil, listes modifiables, aperçu, Annuler et Valider ma configuration.
- Catalogue et stock : recherche, fiche, quantité, historique, seuil et inventaire.
- Vente et caisse : panier, paiement, client pour crédit, reçu et clôture.
- Paramètres : accès, sauvegarde, restauration guidée et configuration de l’activité.

### Expérience utilisateur
Utiliser des libellés français cohérents, des boutons principaux visibles et des erreurs compréhensibles. Afficher une confirmation après validation. Une opération interrompue doit être consultable avant une nouvelle tentative.

Objectifs proposés à mesurer sur les appareils pilotes au sprint 0 avec 1 000 produits fictifs, à ajuster après mesure. Recherche courante en moins de 2 secondes et validation locale d’une vente en moins de 3 secondes hors génération PDF. Observer une vente simple réalisée en moins de 30 secondes après prise en main.

### Fiabilité et sécurité
Transactions atomiques pour les opérations liées. Prix, unités et montants historiques conservés. Droits vérifiés dans les services. Sauvegardes chiffrées avec phrase secrète conservée séparément. Les essais utilisent des données fictives ou une copie autorisée.

---PAGE---
## 8. Données et architecture
### Socle retenu
Flutter et Dart pour Android et Windows, SQLite local avec migrations versionnées. Conserver le pilote FastAPI, SQLAlchemy, Alembic et PostgreSQL existant. Le serveur et la synchronisation ne sont pas requis pour cette bêta locale.

### Données minimales
- Commerce et configuration : identité, devise, profil, version des réglages et date de validation.
- Profil : identifiant, version, propositions de catégories, unités et champs.
- Produit : référence, catégorie, unité de stock, prix, coût, seuil et valeurs descriptives.
- Unité et conversion : identifiants stables, produit concerné, facteur et date d’effet.
- Mouvement : produit, quantité convertie, unité d’origine, motif, date, opérateur et référence.
- Achat, réception, vente, ligne, paiement, retour, session de caisse et inventaire : liens et montants historisés.
- Journal de configuration : auteur, date, version précédente et nouvelle, résumé des changements.

### Intégration
Réutiliser les tables et services existants après audit. Versionner les migrations et les tester sur une copie. Préserver les identifiants et historiques. Une validation de configuration doit être atomique et protéger contre l’écrasement d’une version plus récente.

Les rôles propriétaire, vendeur et responsable stock contrôlent les actions. Seul un administrateur autorisé modifie la configuration. Les rôles existants restent applicables dans les modes simple et avancé.

---PAGE---
## 9. Sprints de réalisation
### Sprint 0 - Audit et cadrage
Vérifier code, écrans, tests et migrations. Marquer chaque exigence comme vérifiée, partielle ou manquante. Choisir le second profil pilote, les appareils et les données de recette. Livrer la liste des écarts prioritaires.

### Sprint 1 - Configuration
Compléter le choix du profil, « Autre activité », la saisie libre, l’aperçu et la validation. Vérifier droits, annulation, persistance et changement de profil. Livrer un parcours démontrable sur deux profils.

### Sprint 2 - Catalogue et stock
Compléter catégories, unités, conversions, champs simples et seuils. Vérifier mouvements, import, inventaire et historique. Livrer les tests de conversion, doublon et permissions.

### Sprint 3 - Comptoir
Vérifier achats, ventes, crédit, retours, caisse et PDF. Corriger les écarts de calcul et les doubles validations. Livrer un parcours complet de réception à clôture.

### Sprint 4 - Bêta et essai
Tester installation, sauvegarde et restauration sur un autre poste compatible. Exécuter la recette sur les plateformes annoncées. Préparer guide et fiche de retour, puis organiser le pilote avec les commerçants.

### Planning proposé
Prévoir à titre indicatif une semaine par sprint si les écarts sont limités et l’équipe disponible. Replanifier après le sprint 0. Le pilote terrain dure deux semaines proposées. Ne pas démarrer de nouveaux modules pendant la stabilisation.

---PAGE---
## 10. Recette de la bêta
### Scénarios prioritaires
- B01 : choisir Quincaillerie, ajouter Peinture, valider puis redémarrer. Les réglages sont conservés.
- B02 : choisir « Autre activité », saisir catégorie et unité. Annuler un brouillon ne change pas la configuration active.
- B03 : après une vente, changer de profil. Stock, historique, prix et droits restent identiques.
- B04 : refuser une conversion négative et une catégorie en double. Un vendeur sans droit ne modifie pas les réglages.
- B05 : réceptionner 2 cartons de 20 pièces. Le stock augmente de 40. Relancer la validation ne l’augmente plus.
- B06 : vendre 3 pièces sur 40. Il reste 37. Un inventaire de 35 produit un ajustement de −2 après approbation.
- B07 : crédit de 100, règlement de 40. Dette de 60 et encaissement de 40. Un retour contrôle le reste retournable.
- B08 : fonds de 100, entrée espèces de 30, remboursement espèces de 10. Théorique de 120. Compter 118 donne un écart de −2.
- B09 : contrôler le PDF, redémarrer, sauvegarder puis restaurer une copie sur un poste compatible. Comparer produits, stock, dettes et caisse.

### Décision de livraison
Noter version, appareil, date, opérateur, résultat attendu et constaté. Bloquer la livraison pour tout écart inexpliqué de stock ou de caisse, perte de données, défaut d’accès ou parcours bloquant.

---PAGE---
## 11. Pilote et livrables
### Essai chez les commerçants
Présenter le choix de profil et recueillir les besoins. Sur données fictives, demander au commerçant d’ajouter un produit, réceptionner, vendre, retourner et clôturer. Observer les difficultés et vérifier son autonomie.

Avant usage réel, définir avec chaque pilote le système faisant foi, la procédure de sauvegarde et le contact de support. Valider les mentions commerciales et obligations locales avec un professionnel compétent. Recueillir les incidents sans données personnelles inutiles.

### Livrables attendus
- Application Android et/ou Windows identifiée, avec installation documentée et périmètre testé.
- Sources, migrations, tests automatisés et rapport de recette des scénarios B01 à B09.
- Guide court illustrant démarrage, configuration, vente, retour, caisse et restauration.
- Fiche de retour avec version, étape, résultat attendu, résultat constaté et impact.
- Liste des limites connues, procédure de récupération et décision du responsable pilote.

### Validation
Le responsable produit confirme le périmètre et la plateforme principale après audit. Le responsable de recette signe la décision de mise en pilote après vérification des critères. Les améliorations sont priorisées selon les retours.

### Références
Ce document consolide les objectifs des cahiers QSM par sprints, bêta Commerce et configuration métier. USMS V2.1 et son avenant restent les références contractuelles indiquées dans le dépôt. Toute divergence contractuelle doit être arbitrée par le responsable.

---PAGE---
## 12. Instruction de développement prête à utiliser
### Prompt pour Codex
Développe la bêta QSM décrite dans docs/CAHIER_DES_CHARGES_BETA_QSM_PERSONNALISABLE.md. Lis les instructions du dépôt et vérifie les fonctions existantes. Commence par le sprint 0, puis réalise uniquement le sprint sélectionné par le responsable.

Conserve Flutter, SQLite et le socle existant. Réutilise les composants opérationnels. Préserve les données et les modifications présentes. Utilise des bases de test et des migrations versionnées si nécessaire.

Pour chaque exigence du sprint, indique son état, implémente les écarts nécessaires et ajoute les tests ciblés. Vérifie les critères B01 à B09 applicables. Exécute les contrôles pertinents et consigne les résultats et limites.

Ne lance aucune synchronisation, extension sectorielle ou refonte générale. Ne publie rien en production. Présente les fichiers modifiés, tests réussis ou échoués et critères restant ouverts. Arrête-toi à la fin du sprint sélectionné.

### Avant de passer au sprint suivant
Le responsable examine la démonstration et les preuves. Une fonction non testée reste à vérifier. Si un défaut bloque la vente, la sécurité ou la cohérence des données, corriger puis rejouer le scénario concerné.

### Décision de pilote
Responsable __________________    Date __________________
Version _______________________    Plateforme ____________
Décision et réserves ______________________________________
