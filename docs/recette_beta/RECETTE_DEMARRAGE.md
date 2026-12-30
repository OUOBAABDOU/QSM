# Recette de la bêta Commerce

Référence du périmètre [cahier des charges](../CAHIER_DES_CHARGES_BETA_COMMERCE.md).

## Identification de l’essai

| Champ | Valeur |
| --- | --- |
| Version et numéro de build | À renseigner |
| Plateforme et appareil | À renseigner |
| Date et opérateur | À renseigner |
| Devise et unité de référence | À confirmer avec le pilote |
| Base de démonstration | À identifier |

Effectuer la recette sur une base de démonstration indépendante. Refaire la fiche pour chaque plateforme annoncée. Les résultats ci-dessous restent à constater sur appareil.

## Scénarios

| Test | Résultat attendu | Résultat constaté | Statut |
| --- | --- | --- | --- |
| R01 | Installation, démarrage et profil retrouvé | À renseigner | Non exécuté |
| R02 | Import de 100 produits, ligne 51 signalée avant validation, correction puis import | À renseigner | Non exécuté |
| R03 | Stock initial conforme au fichier | À renseigner | Non exécuté |
| R04 | Réception de 2 cartons de 20, entrée de 40 pièces si conversion activée | À renseigner | Non exécuté |
| R05 | Vente de 3 pièces, stock diminué de 3 et encaissement correspondant | À renseigner | Non exécuté |
| R06 | Crédit identifié, règlement partiel et reste correct | À renseigner | Non exécuté |
| R07 | Retour d’une pièce lié à la vente, stock et montant cohérents | À renseigner | Non exécuté |
| R08 | Clôture avec espèces attendues, comptées et écart correct | À renseigner | Non exécuté |
| R09 | Facture et reçu PDF lisibles avec numéro, date, identité et montants | À renseigner | Non exécuté |
| R10 | Journée distinguant ventes, encaissements, remboursements et dépenses | À renseigner | Non exécuté |
| R11 | Restauration d’une copie sur environnement compatible avec données retrouvées | À renseigner | Non exécuté |
| R12 | Opérations retrouvées après fermeture et réouverture | À renseigner | Non exécuté |
| R13 | Vente réalisée par un commerçant avec le guide, difficultés consignées | À renseigner | Non exécuté |

## Données d’import

Les fichiers `produits_100_une_erreur.csv` et `produits_100_valides.csv` contiennent des articles fictifs. Le premier comporte un prix invalide à la ligne 51. Le second contient les mêmes articles avec ce prix corrigé. Vérifier l’aperçu avant toute validation.

## Exemple de calcul métier

Avec un stock initial nul et un prix de vente de 150 par pièce, réceptionner 40 pièces. Vendre 3 pièces au comptant pour 450. Le stock attendu est 37. Retourner une pièce avec remboursement intégral de cette pièce donne un stock de 38 et un remboursement de 150. Les espèces nettes liées à ces opérations sont 300, hors fonds initial et autres mouvements.

## Décision

Consigner pour chaque anomalie le test, la version, les étapes, le résultat attendu, le résultat constaté et l’impact. Indiquer les tests non applicables avec leur justification. La diffusion attend la réussite des tests applicables, la démonstration de restauration et la validation du propriétaire pilote.
