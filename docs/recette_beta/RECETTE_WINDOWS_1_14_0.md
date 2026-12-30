# Rapport de recette Windows QSM 1.14.0+28

## Décision

**Bêta pilote en attente.** La compilation Windows debug et les tests métier ciblés réussissent. La recette interactive complète, la restauration sur un autre poste et l’essai avec un commerçant restent à valider.

## Environnement

- Windows, projet Flutter QSM 1.14.0+28.
- Démonstration compilée avec `QSM_DEMO_RUN=20261229_01`.
- Programme dans `QSM_Prototype/output/windows/QSM_1.14.0_28_demo_20261229_01/qsm.exe`.
- Base de démonstration séparée dans le dossier Documents de QSM, sous `qsm_demo_20261229_01`. La base habituelle `qsm` a été conservée.
- Le premier écran Windows affiche « Créer le compte propriétaire » et « Version 1.14.0 ».

## Résultats automatisés

Deux sélections Flutter ont terminé avec un code de sortie 0, respectivement 22 et 13 tests réussis. Un nouveau scénario indépendant a également réussi, soit **36 réussites et aucun échec dans ces trois exécutions**. Une exécution plus large a été interrompue et ne compte pas comme suite validée.

Le nouveau scénario utilise une base temporaire et vérifie les étapes suivantes sur les mêmes données fictives.

| Étape | Résultat vérifié |
| --- | --- |
| Stock initial | 0 pièce |
| Réception | 40 pièces |
| Vente de 3 pièces à 150 | 450 au total, stock de 37 |
| Règlement partiel | 200 reçus, reste dû de 250 |
| Caisse avec fonds initial de 100 | 300 attendus, 299 comptés |
| Réouverture SQLite | Vente retrouvée, stock de 37 et reste dû de 250 |

Les tests ciblés couvrent aussi les imports CSV/XLSX, le catalogue, les achats, les mouvements de stock, la caisse, les ventes et les documents. Ils s’exécutent sur Windows dans Flutter et ne remplacent pas une recette manuelle du programme compilé.

## Suivi R01 à R13

| Test | État | Observation |
| --- | --- | --- |
| R01 | Partiel | Démarrage, création du propriétaire par l’utilisateur et connexion observés sur la démonstration. |
| R02 | Automatisé réussi | Lecture et validation des fichiers de recette testées. Import dans la fenêtre à vérifier. |
| R03 | Réussi sur la démonstration | Réception et sortie visibles dans l’historique du stock. |
| R04 | Partiel | Réception d’une pièce réussie sur Windows. Réception de 40 pièces testée automatiquement. Conversion de 2 cartons de 20 à vérifier dans le parcours Commerce. |
| R05 | Réussi sur la démonstration | Vente V d’une pièce à 2 XOF validée après ouverture de caisse. Stock final 0. |
| R06 | Automatisé réussi | Crédit, règlement partiel et reste dû vérifiés. |
| R07 | Automatisé réussi | Retour client et remise en stock couverts par le test POS ciblé. |
| R08 | Réussi sur la démonstration | Clôture avec 2 XOF théoriques et 2 XOF comptés. Écart affiché de 0. |
| R09 | Partiel | Reçu REC-000001 enregistré en PDF A4 et rendu visuellement lisible. Impression physique et facture à vérifier. |
| R10 | Partiel | Résumé journalier affiche 1 vente et 2 XOF encaissés. Accueil affiche encore 0 XOF après retour. |
| R11 | À faire | Restauration d’une copie sur un autre poste. |
| R12 | Partiel | Réouverture SQLite testée automatiquement. Fermeture et réouverture de l’application à vérifier. |
| R13 | À faire | Essai autonome par un commerçant pilote. |

## Anomalie corrigée

L’ancien écran de connexion affichait « Version 1.13.0 » dans la candidate 1.14. Le libellé a été mis à jour dans `lib/screens/sign_in_screen.dart`. La nouvelle compilation de démonstration affiche « Version 1.14.0 ».

## Limites et suite

L’utilisateur a terminé la création et la connexion du propriétaire de démonstration. Les essais visuels ont ensuite créé le produit « Test », le fournisseur F, la commande R, la réception B et la vente V. Ces opérations ont été réalisées dans la base de démonstration avec les validations de l’utilisateur.

## Anomalie de l’accueil

Après validation de V, le résumé journalier affichait 1 vente, 2 XOF de ventes et 2 XOF encaissés. L’accueil « Mon commerce » affichait toujours 0 XOF pour les ventes et encaissements, y compris après retour du résumé. L’historique du stock montrait une entrée B de 1 pièce et une sortie V de 1 pièce. Le détail de caisse indiquait 2 XOF théoriques, puis 2 XOF comptés et un écart de 0 à la clôture.

Reproduction proposée avec les données ci-dessus. Vérifier le rafraîchissement de l’accueil après retour des modules et comparer les totaux au résumé journalier. L’origine technique reste à confirmer.

Restent à vérifier sur l’application compilée les imports, le crédit et son règlement, le retour, la conversion carton/pièce, la persistance après redémarrage, la restauration sur un autre poste et l’impression physique. L’essai pilote et la signature de la décision d’architecture restent nécessaires au passage en bêta.

## Contre-essai de la correction de l’accueil

La nouvelle compilation Windows se trouve dans `QSM_Prototype/output/windows/QSM_1.14.0_28_demo_fix_accueil_01`. Elle utilise la même base de démonstration.

Le rappel de `setState` renvoyait un Future et provoquait une assertion Flutter en debug. Le chargement est désormais créé avant le rappel synchrone. Le test `simple_home_summary_test.dart` reproduit le retour à l’accueil après une vente et réussit avec la correction. Le scénario `recette_commerce_windows_test.dart` réussit également.

Sur Windows, l’accueil corrigé et le résumé journalier affichent chacun 2 XOF de ventes et 2 XOF d’encaissements. Le retour du résumé conserve ces montants. La validation visuelle d’une nouvelle vente avec le binaire corrigé reste à faire.

## Compilation Android après correction

Le 29 décembre 2026, la compilation Flutter Android debug de la version 1.14.0+28 a terminé avec le code 0. L'APK est disponible dans QSM_Prototype/output/android/QSM_1.14.0_28_fix_accueil_debug.apk.

Cette compilation utilise la configuration Android par défaut, sans définition QSM_DEMO_RUN. Aucun essai sur téléphone ni installation n'a été effectué pour cet APK. Vérifier les données existantes et la compatibilité de mise à jour avant installation. La recette Android reste à réaliser.

## Décision actuelle

Bêta pilote en attente. Le contre-essai Windows confirme les totaux existants après navigation. Le parcours d'une nouvelle vente sur le binaire corrigé, les autres points de recette manuels et les critères de passage restent à valider.

## Nouvelle exécution automatisée

Le 29 décembre 2026, une sélection élargie de neuf fichiers de tests Flutter a terminé avec le code 0, soit 60 tests réussis et aucun échec. Elle inclut les imports, le catalogue, les opérations commerciales, le scénario de recette et la régression de l'accueil. Les données SQLite des scénarios de recette utilisent des emplacements temporaires.

Ce résultat complète la recette Windows. Les essais sur appareil, l'impression physique, la restauration sur un autre poste et l'essai autonome du commerçant restent ouverts. La décision de passage en bêta reste en attente.

## Essais sur appareils du 29 décembre 2026

### Windows

Dans la base de démonstration séparée, création d'une commande r2, réception d'une pièce Test, création puis validation de la vente v2 à 2 XOF en espèces après ouverture de caisse. La liste affiche la vente validée. L'accueil et le résumé affichent 4 XOF de ventes et d'encaissements pour deux ventes. Le solde théorique de la session ouverte est de 2 XOF.

Une tentative de référence r déjà utilisée a affiché une erreur SQLite brute. La création refuse désormais le doublon avec un message lisible. Le test automatisé de régression réussit. Cette correction du code source reste à recompiler et à vérifier visuellement.

### Android

L'APK QSM Essai a été compilé et installé avec succès sur le téléphone connecté, sous un identifiant distinct de l'application habituelle et avec une base de démonstration séparée. L'écran « Créer le compte propriétaire », version 1.14.0, a été observé sur le téléphone. La création du propriétaire et le parcours vente/stock/caisse Android restent à effectuer.

La restauration sur un autre ordinateur, l'impression physique et l'essai autonome du commerçant restent ouverts. Décision bêta pilote en attente.

## Recette réelle Windows et Android — 29 décembre 2026

Ce bilan remplace les statuts historiques ci-dessus pour les parcours décrits ici. Les opérations ont été réalisées sur des bases de démonstration isolées.

| Parcours | Windows | Android |
| --- | --- | --- |
| Connexion et accueil Commerce | Réussi | Réussi |
| Produit et fournisseur | Création observée | Création observée |
| Commande et réception | r2, une pièce reçue | ACH001, B001, une pièce reçue |
| Vente au comptant | v2, 2 XOF, validée | V001, 150 XOF, validée |
| Accueil et résumé | 2 ventes cumulées, 4 XOF encaissés | 1 vente, 150 XOF encaissés |
| Clôture de caisse | 2 XOF théoriques et comptés, écart 0 | 150 XOF théoriques et comptés, écart 0 |
| Référence de commande en double | Message lisible vérifié sur la nouvelle compilation | Correction non incluse dans l'APK testé |

La compilation Windows corrigée est dans QSM_Prototype/output/windows/QSM_1.14.0_28_demo_fix_doublon_02. Le contrôle de doublon a été ajouté dans le dépôt des achats et son test de régression a réussi. L'APK Android installé est QSM_1.14.0_28_essai_isole.apk. Il précède cette correction.

Sur Android, la marge est indisponible pour la vente de test, car le coût historique est nul ou absent. Le coût unitaire de la commande de test était laissé à 0. Une recette avec coût renseigné reste utile.

Restent ouverts les imports dans les interfaces, le crédit et son règlement, le retour client, la conversion carton/pièce, la restauration sur un autre appareil, l'impression physique et l'essai autonome du commerçant. Les tests automatisés couvrent plusieurs de ces parcours. La décision de bêta pilote reste en attente.

## Complément de recette réelle — crédit, retour et sauvegarde

Les opérations suivantes ont été effectuées dans les démonstrations isolées. Ces résultats complètent les statuts historiques précédents.

| Parcours | Windows | Android |
| --- | --- | --- |
| Crédit | v3 validée pour 2 XOF, créance de 2 XOF visible sur le client | V002 validée pour 150 XOF |
| Règlement | Encaissement de 1 XOF sur v3, mouvement visible | Encaissement de 50 XOF sur V002, mouvement visible |
| Retour | tr3 sur v2, avoir de 2 XOF visible après remboursement | RET002 sur V002, remboursement de 50 XOF et créance finale de 0 FCFA |
| Caisse | Refus du remboursement lorsque les espèces sont insuffisantes, puis succès après une entrée fictive de 1 XOF | Clôture à 0 XOF théorique et compté, écart 0 |
| Stock | Réception puis vente de v3 effectuées | Historique RET002 visible et stock réintégré |
| Carton/pièce | Parcours visuel restant | ACH003 et B003 pour 2 cartons de 20, stock du dépôt passé de 1 à 41 pièces |

Sur Android, l’accueil après retour affichait 300 XOF de ventes, 200 XOF d’encaissements et 50 XOF de remboursements. Le relevé client affichait une créance nulle.

### Sauvegarde Android vers Windows

Une sauvegarde chiffrée créée depuis QSM Essai a été exportée sur le téléphone puis copiée dans `tmp/QSM-android-recette.qsmbackup`. Le test Flutter `recette_archive_android_test.dart` a restauré cette archive dans une base Windows temporaire. Le mauvais mot de passe a été refusé. Le contrôle d’intégrité SQLite et celui des clés étrangères ont réussi. Les ventes V001 et V002 et un retour étaient présents. Les sessions de connexion de la source ont été supprimées conformément au comportement de restauration.

Ce test valide le transfert des données par le moteur de restauration sur Windows. Le parcours de restauration dans l’interface du programme Windows sur un autre poste physique reste à vérifier. La sauvegarde contient des données de démonstration et doit rester protégée.

### Redémarrage et limites

QSM Essai a été arrêté puis relancé sur Android. L’écran de connexion version 1.14.0 est apparu. La reconnexion et la vérification des données après ce redémarrage n’ont pas été effectuées. Le contrôle du contenu de l’archive a été réalisé séparément sur Windows.

La décision de bêta pilote reste en attente. Les imports dans l’interface, la conversion sur Windows, l’impression physique, le parcours de restauration sur un autre poste physique et l’essai autonome d’un commerçant restent ouverts. L’APK testé précède toujours la correction du doublon de commande.

### Mise à jour Android et contre-essai du doublon

L’APK `QSM_Prototype/output/android/QSM_1.14.0_28_essai_fix_doublon.apk` a été compilé avec succès puis installé en mise à jour de QSM Essai, en conservant les données de démonstration. Après reconnexion, l’accueil a retrouvé les totaux de 300 XOF de ventes, 200 XOF d’encaissements et 50 XOF de remboursements. Une tentative de nouvelle commande ACH003 a affiché « Cette référence de commande existe déjà. » Aucun doublon n’a été enregistré.

La compilation signale des avertissements de compatibilité future pour Gradle, Android Gradle Plugin et Kotlin. Ils n’ont pas empêché la compilation debug.

La persistance après redémarrage Android et le refus visuel du doublon sont désormais vérifiés. Les autres limites mentionnées au paragraphe précédent restent ouvertes.

## Complément de recette — import Android et tests ciblés

Sur QSM Essai Android, le sélecteur de fichiers a ouvert les deux fichiers CSV de recette. Le fichier avec erreur a donné 100 lignes lues, 99 prêtes et 1 erreur au prix de vente de la ligne 51. Le fichier valide a donné 100 lignes prêtes et 0 erreur. Après confirmation de l’import dans la base de démonstration, le catalogue affichait 101 produits, dont les références BETA-001 et suivantes.

Sur Windows, une nouvelle exécution ciblée de quatre fichiers de tests Flutter a réussi avec 30 tests et un code de sortie 0. Elle couvre notamment les imports, la conversion carton/pièce, la sauvegarde et les opérations commerciales. La vérification visuelle de l’import et de la conversion dans le programme Windows compilé reste ouverte. Le lancement de la fenêtre pour cette vérification a été refusé par la validation de Computer Use, qui a identifié Google Chrome comme application à activer.

La décision d’architecture en faveur de FastAPI a été exprimée par le demandeur dans le document de décision. La signature et la date formelles restent à renseigner. La restauration via l’interface sur un autre ordinateur physique, l’impression physique et l’essai autonome par un commerçant restent à réaliser. Décision de passage en bêta toujours en attente.

## Profil Commerce simplifié — validation du code

Le mode simplifié est désormais imposé par défaut, y compris pour les anciennes préférences avancées. L’accès avancé doit être activé explicitement par un compte autorisé à gérer les paramètres. Les modules complémentaires sont masqués dans le mode simplifié et désactivés par défaut. Les données existantes sont conservées.

Les tests ciblés des préférences et de l’accueil ont réussi. Les compilations de validation Windows debug et Android QSM Essai ont réussi avec une base de démonstration séparée. La vérification visuelle de cette nouvelle compilation sur les appareils reste à effectuer. Flutter a signalé des informations de style et de dépréciation pendant l’analyse, ainsi que des avertissements de compatibilité future Gradle, AGP et Kotlin pendant la compilation Android.

## Complément Windows — import réel dans la candidate 1.14.0+28

L’interface de démonstration Windows a chargé `produits_100_une_erreur.csv` et affiché 100 lignes lues, 99 prêtes et une erreur de prix de vente à la ligne 51. Avec `produits_100_valides.csv`, elle a affiché 100 lignes prêtes, aucune erreur. Après confirmation de l’import, le catalogue affichait 102 produits, dont BETA-001 et les suivants. Les données restent dans la base de démonstration.

### Conversion Windows

Sur le produit de démonstration BETA-001, la conversion « 1 carton = 20 pièce » a été créée et affichée dans l’écran des conversions. La commande R-CONV-WIN-01 de 2 cartons a été enregistrée, puis la réception B-CONV-WIN-01 validée avec autorisation. Le statut est passé à « Réceptionnée ». L’écran de stock affiche 40 pièces physiques et 40 disponibles au dépôt principal, soit 2 × 20.
