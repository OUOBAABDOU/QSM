# Rapport de vérification — Bêta QSM personnalisable

Date : 29 décembre 2026

## Résultats automatisés et builds

- **78 tests automatisés réussis** avec `flutter test --no-pub` après correction de l’accès aux catégories sur les anciennes bases.
- Migrations SQLite validées depuis les schémas 1, 2, 18, 19, 20, 21, 26, 29 et 31.
- Construction Android debug réussie et application relancée sur le Samsung SM A145P, Android 13. Aucun crash fatal relevé dans les logs au démarrage.
- Construction Windows debug réussie et application ouverte sur Windows 10.
- Analyse Flutter terminée sans erreur ni avertissement bloquant. Elle remonte 187 informations de lint/dépréciation ; la commande retourne un code non nul à cause de ces informations.

## Parcours manuels sur Android

Les opérations ont été réalisées dans l’application avec des données fictives identifiées par `ESSAI_BETA` et `TEST`.

- Contrôle de l’écran de configuration de l’activité et activation du mode avancé.
- Création de deux produits de test et vérification de leur présence dans le catalogue.
- Création du fournisseur `FOURNISSEUR_TEST`.
- Création de la commande `ACH_TEST_001` pour 10 unités, puis réception complète `REC_TEST_001` au dépôt principal.
- Création de la vente `VTE_TEST_001` pour 2 unités à 150 XOF chacune ; total affiché : 300 XOF.
- Vérification du blocage de validation lorsqu’aucune session de caisse n’est ouverte.
- Ouverture de la caisse principale, réservation du stock puis encaissement espèces et validation de la vente.
- Vérification de l’état « Validée » dans la liste des ventes et du stock restant : 8 unités au dépôt principal (10 reçues moins 2 vendues).

## Parcours manuels sur Windows

- Ouverture de la version debug sur Windows 10 et navigation dans l’accueil, l’état du stock et l’historique des mouvements.
- Le jeu affiché est le jeu de démonstration existant (`BETA-001`, etc.). Les quantités et alertes de stock sont visibles.
- Vérification de l’écran Caisse : aucune session n’est ouverte.
- Aucun enregistrement métier n’a été ajouté ou modifié sur Windows pendant ce contrôle.

## Limites et points à noter

- Les parcours métier de bout en bout ont été exécutés sur Android. Sur Windows, les contrôles sont restés en lecture seule ; le scénario de vente/encaissement n’y a pas été rejoué.
- Lors de la mise à jour Android, Flutter a affiché **« Uninstalling old version »** avant l’installation. Les données locales de l’installation Android précédente peuvent donc avoir été supprimées. Les données de test décrites ci-dessus sont celles créées après la mise à jour.
- Cette vérification manuelle couvre les parcours décrits ci-dessus ; elle ne remplace pas une campagne complète sur chaque fonction ou appareil.

## Fichiers de test

- Android : `output/android/QSM_1.14.0_28_configuration_beta_personnalisable_debug.apk`
- Windows : `output/windows/QSM_1.14.0_28_configuration_beta_retest_debug/qsm.exe`
- Guide de parcours : `docs/guide_test_beta_personnalisable.md`
