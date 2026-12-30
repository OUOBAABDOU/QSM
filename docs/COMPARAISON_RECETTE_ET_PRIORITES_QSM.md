# QSM — Comparaison de la recette Windows et des priorités

Références [cahier des charges Commerce](CAHIER_DES_CHARGES_BETA_COMMERCE.md), [recette Windows](recette_beta/RECETTE_WINDOWS_1_14_0.md) et [feuille de route](FEUILLE_DE_ROUTE_QSM.md).

## Décision

Maintenir la candidate 1.14.0+28 en recette. La démonstration Windows confirme une réception, une vente, le mouvement de stock, l’encaissement, la clôture et la génération d’un reçu. L’accueil affiche des totaux incohérents avec le résumé journalier après la vente. Corriger et re-tester cet écart avant le pilote. La restauration sur un autre poste reste une condition de passage.

Les trois exécutions automatisées terminées totalisent 22, 13 et 1 réussites. Elles apportent des preuves métier ciblées. Elles ne constituent pas une recette complète des applications compilées.

## Couverture fonctionnelle

| Référence | Preuve disponible | Suite nécessaire |
| --- | --- | --- |
| F01 Configuration | Premier démarrage et connexion observés | Vérifier nom du commerce, devise et paramètres après redémarrage. |
| F02 Catalogue | Création du produit Test dans Windows | Vérifier recherche, modification, référence unique et archivage sur données fictives. |
| F03 Import | CSV/XLSX et fichiers de recette réussis automatiquement | Importer les 100 lignes avec erreur, la corriger puis vérifier le résultat dans la fenêtre. |
| F04 Stock | Historique de B et V, stock final nul après entrée et sortie d’une pièce | Vérifier stock initial importé, comptage et mouvements justifiés. |
| F05 Achats | Commande R et réception B d’une pièce réussies | Tester une réception partielle. Confirmer avec le pilote le besoin carton/pièce puis tester 2 × 20 si applicable. |
| F06 Vente | V validée à 2 XOF avec une pièce | Refaire R05 avec 3 pièces et comparer stock et caisse. |
| F07 Caisse | 2 XOF théoriques, 2 comptés, écart 0 | Vérifier dépenses et clôture avec écart volontaire sur la base de test. |
| F08 Crédit | Règlement partiel et reste dû réussis automatiquement | Réaliser la vente à crédit et le règlement depuis Windows, vérifier le résumé par date. |
| F09 Retours | Retour et remise en stock couverts par le test POS | Tester un retour lié à une vente et vérifier stock, remboursement et journée. |
| F10 Documents | Reçu PDF A4 généré et lisible | Vérifier une facture, les mentions locales et l’impression annoncée. Tester le partage Android séparément. |
| F11 Journée | Résumé journalier correct pour V, accueil à 0 | Corriger le décalage et vérifier les totaux après chaque opération. |
| F12 Sauvegarde | Aucune restauration sur un autre poste démontrée dans cette recette | Sauvegarder une copie de test et la restaurer sur un poste compatible, puis comparer les données. |
| F13 Interface simple | Quatre actions principales visibles | Vérifier les parcours restants et observer un commerçant avec le guide. |

## Ordre de travail

1. **P0 — Totaux de l’accueil.** Reproduire avec une vente validée et un encaissement. Comparer accueil, résumé, stock et caisse après retour des écrans. Ajouter un test de rafraîchissement et revalider sur Windows et Android. La cause reste à établir.
2. **P0 — Recette métier chiffrée.** Exécuter R02 à R10 sur une base isolée. Consigner quantités, montants attendus et constatés, références et écarts. Couvrir crédit, retour, réception partielle et conversion si elle est retenue.
3. **P0 — Récupération.** Vérifier R11 sur un autre poste compatible et R12 après fermeture puis réouverture. Comparer produits, stock, ventes, crédit et caisse.
4. **P0 — Plateformes et décision.** Refaire les scénarios applicables sur Android et Windows, identifier les builds et confirmer les retouches de présentation. Obtenir la signature de la décision d’architecture et la validation du propriétaire pilote.
5. **P1 — Livraison pilote.** Vérifier facture, reçu, impression et partage annoncés. Compléter le guide et la collecte des retours. Faire réaliser R13 par un commerçant et noter les difficultés.

## Conditions de passage

La bêta pilote reste en attente tant que les P0 applicables ne sont pas validés et que les livrables P1 annoncés ne sont pas prêts. Une fois le pilote lancé, suivre les retours pendant deux semaines chez deux à trois quincailleries avant la décision de stabilité commerciale.

Les fonctions avancées restent hors du parcours principal de la bêta. Les évolutions v2.0 attendent la stabilisation du socle local et une demande confirmée.
