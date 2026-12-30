# Résultats des tests métier automatisés

Exécution du 28 décembre 2026 sur l’environnement Windows de développement. Projet Flutter 1.13.0+27, base locale temporaire pour les tests SQLite.

**35 tests réussis, 0 échec**. Code de sortie 0. La sélection couvre les imports CSV/XLSX, le catalogue, les écrans de base, les achats, le stock, la caisse, les ventes et les documents commerciaux. Les tests d’interface sont exécutés par Flutter en simulation.

| Parcours | Couverture observée |
| --- | --- |
| R02 | Lecture CSV/XLSX, aperçu et erreurs de cellule, fichier de 100 références |
| R03–R05 | Tests métier de stock, réception, conversion, vente et caisse |
| R06 | Règlement partiel à crédit à confirmer par un essai dédié |
| R07 | Retour client avec remise en stock et remboursement dans le scénario POS |
| R08 | Calcul et clôture de caisse dans les tests métier |
| R09–R10 | Montants et numérotation des documents, rapport consolidé |
| R01, R11–R13 | Recette sur appareils et validation du pilote encore nécessaires |

Ces résultats attestent la réussite des assertions exécutées. Ils ne valident pas l’installation Android ou Windows, l’impression physique, le partage natif, la restauration sur un autre poste ou le parcours autonome d’un commerçant. La fiche de réception reste à renseigner après ces essais.

Un essai supplémentaire du résumé distinguant vente à crédit et encaissements a réussi dans `usms_experience_test.dart`. Le règlement partiel de crédit reste à vérifier séparément. L’accueil simplifié affiche désormais les remboursements. L’analyse Dart de ce fichier se termine sans erreur, avec sept indications de style ou de dépréciation.

Les suites sélectionnées sont `beta_import_fixture_test.dart`, `imports_test.dart`, `catalogue_sqlite_test.dart`, `operations_08_test.dart`, `operations_16_test.dart`, `ui_foundations_test.dart` et `modules_sqlite_test.dart`, avec un filtre sur les noms des scénarios métier. Les parcours de synchronisation multi-appareils restent hors du périmètre de cette exécution.
