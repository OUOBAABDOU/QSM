# Rapport de projet QSM

**Situation au 29 décembre 2026** — Bêta Commerce, version déclarée 1.13.0+27.

## 1. Synthèse pour le responsable du projet

QSM (Quincaillerie Stock Manager) vise la gestion quotidienne d’une petite quincaillerie. Le périmètre de réception couvre un commerce, un poste principal et un emplacement principal. Le client Flutter fonctionne localement sur Android et Windows.

**Décision actuelle : poursuivre la recette, diffusion bêta suspendue.** Les parcours métier disposent de tests automatisés et l’accueil Commerce a été observé sur un Samsung SM-A145P. La réception complète sur appareils, la restauration et la validation par un commerçant restent à réaliser. Windows doit être validé séparément.

La dernière compilation Android debug et son installation sur le Samsung ont réussi. Le nouvel accueil simplifié et l’écran Ventes ont été observés. Deux retouches de présentation réalisées après cette compilation restent à inclure dans un prochain APK.

## 2. Références et périmètre

- [Cahier des charges bêta Commerce](CAHIER_DES_CHARGES_BETA_COMMERCE.md) — référence de réception du pilote.
- [Adaptation USMS V2.1](USMS_V2_1_ADAPTATION.md) — couverture plus large du produit, avec historique de réalisation.
- [Décision d’architecture API](DECISION_ARCHITECTURE_API.md) — maintien de FastAPI confirmé par le demandeur, signature formelle à consigner.
- [Suivi du périmètre Commerce](recette_beta/PERIMETRE_COMMERCE.md), [fiche de recette](recette_beta/RECETTE_DEMARRAGE.md) et [résultats automatisés](recette_beta/RESULTATS_AUTOMATISES.md).

Le propriétaire configure le commerce et consulte les résultats. Le vendeur recherche, vend et encaisse. Le responsable de stock réceptionne et compte les articles. Le fonctionnement local est privilégié pendant le pilote.

## 3. Architecture et composants

| Composant | Situation |
| --- | --- |
| Client | Flutter, interface adaptative Android et Windows, stockage local SQLite. |
| Métier | Catalogue, unités, mouvements, achats, ventes, caisse, documents et rapports dans les dépôts Dart. |
| Documents | Génération PDF locale. Le partage Android et les méthodes de remise doivent être vérifiés sur appareil. |
| Serveur pilote | FastAPI, SQLAlchemy, Alembic et PostgreSQL. Les parcours connectés restent une expérimentation séparée. |
| Autres plateformes | Web et iOS reportés pour cette bêta. |

Le maintien de FastAPI évite une réécriture du serveur existant. La synchronisation entre appareils exige une recette dédiée avec coupures réelles avant toute annonce de disponibilité.

## 4. Couverture du périmètre Commerce

Les états ci-dessous indiquent la présence de fonctions et les preuves disponibles. La réception sur appareil reste indépendante des tests automatisés.

| Référence | État observé | Reste à valider |
| --- | --- | --- |
| F01 Configuration | Configuration initiale et devise présentes | Redémarrage sur chaque plateforme et identité retrouvée. |
| F02 Catalogue | Création, modification, recherche, archivage couverts par des tests locaux | Essai complet sur appareil. |
| F03 Import | Lecture CSV/XLSX et aperçu testés, fichiers de 100 références fournis | Import invalide puis corrigé sur les appareils retenus. |
| F04 Stock | Mouvements, historique et inventaire présents, tests métier réussis | Contrôle des quantités et motifs sur appareil. |
| F05 Achats | Fournisseurs et réceptions partielles présents, scénarios automatisés réussis | Réception réelle et solde restant à recevoir. |
| F06 Vente | Vente et encaissement POS testés localement | Parcours complet depuis l’accueil du téléphone et du PC. |
| F07 Caisse | Sessions et calculs testés localement | Clôture avec comptage et écart sur appareils. |
| F08 Crédit | Vente à crédit et distinction ventes/encaissements testées | Règlement partiel, solde client et absence de double comptage à confirmer. |
| F09 Retours | Retour avec remise en stock et remboursement testé dans un scénario POS | Vérification de la pièce retournée et du document sur appareil. |
| F10 Documents | Montants et numérotation testés | Lisibilité PDF, impression et remise sur chaque plateforme. |
| F11 Journée | Résumé distinct ventes, encaissements, remboursements, dépenses et alertes ; remboursement visible sur Samsung | Vérifier les totaux après opérations datées. |
| F12 Sauvegarde | Fonctions locales présentes | Démontrer sauvegarde et restauration d’une copie de test sur un poste compatible. |
| F13 Interface | Accueil Commerce automatique observé sur Samsung | Vente autonome par un commerçant et validation des menus sur Windows. |

Les conversions carton/pièce sont disponibles dans le code et couvertes par des scénarios locaux. Leur besoin et leurs règles doivent être confirmés avec le pilote.

## 5. Masquage des fonctions avancées

Le mode Commerce simplifié est sélectionné automatiquement à la première utilisation de cette version pour chaque utilisateur. Il donne accès à Vendre, Ajouter un produit, Approvisionner et Voir ma journée. Les devis, chantiers, transferts, tarifs multiples, réservations et paiements mixtes sont retirés du parcours simple. Les champs de lots et séries sont masqués dans les parcours simplifiés concernés.

Le mode avancé reste disponible depuis le menu d’interface pour traiter les dossiers historiques qui nécessitent ces fonctions. Le choix explicite est mémorisé. Le code et les données existantes sont conservés. Les opérations historiques avec traçabilité peuvent nécessiter le mode avancé.

Sur le Samsung, l’accueil et l’écran Ventes sans création de devis ont été observés. L’écran Approvisionnement a également été ouvert. La totalité des formulaires avancés et des cas historiques reste à vérifier sur appareil. Après l’installation, le libellé du catalogue de ventes vide et le défilement des onglets Achats ont été corrigés dans les sources. Ces deux retouches attendent une nouvelle compilation.

## 6. Résultats de vérification

- Une sélection de **35 tests métier Flutter** a réussi avec un code de sortie nul. Elle couvre notamment import, catalogue, stock, achats, ventes, caisse et documents.
- Un test supplémentaire du résumé d’une vente à crédit a réussi. Un autre essai du mode Commerce par défaut et du changement de mode a réussi.
- L’analyse Dart s’est terminée sans erreur bloquante. Elle a relevé des indications de style et de dépréciation dans le dépôt.
- La compilation Android debug a réussi et la mise à jour sur le Samsung a conservé les données. L’accueil affichait séparément les remboursements.
- Aucun produit, paiement ou vente de démonstration n’a été enregistré pendant cette vérification visuelle.
- Le document USMS conserve un historique de 72 tests Flutter et 21 tests backend réussis lors d’un contrôle antérieur. Ce bilan historique demande une nouvelle exécution avant livraison.

La recette automatisée utilise des bases temporaires et des écrans simulés. La réussite des assertions ne constitue pas une réception matérielle complète. Les résultats R01 à R13 doivent être renseignés par plateforme avec version, appareil, date et opérateur.

## 7. Risques et points ouverts

| Priorité | Point ouvert | Action attendue |
| --- | --- | --- |
| P0 | Écarts possibles entre stock, vente, crédit et caisse sur le parcours complet | Exécuter les scénarios chiffrés et comparer chaque mouvement et chaque solde. |
| P0 | Restauration non démontrée sur un autre poste compatible | Restaurer une copie de démonstration et comparer produits, stocks et opérations. |
| P0 | Réception Windows non effectuée | Installer une version identifiée, redémarrer et rejouer les scénarios applicables. |
| P0 | Android observé visuellement, transactions non réceptionnées | Exécuter R02 à R12 sur base de démonstration et consigner les résultats. |
| P1 | PDF, impression et partage selon appareil | Ouvrir les documents, vérifier les montants et documenter la méthode de remise validée. |
| P1 | Libellés et onglets | Intégrer les deux retouches récentes au prochain APK et vérifier la lisibilité. |
| P1 | Guide et autonomie | Faire réaliser une vente à un commerçant et consigner les difficultés. |
| Produit | Devise, crédit, conversions et mentions locales | Confirmer les besoins avec le pilote et faire valider les obligations locales par un professionnel compétent. |

## 8. Plan de travail avant diffusion

1. Préparer une base de démonstration et identifier précisément le build de chaque plateforme.
2. Exécuter R01 à R13 selon leur applicabilité. Utiliser les [fichiers de démonstration](recette_beta/) pour les imports. Noter les écarts avec les montants attendus et constatés.
3. Corriger les blocages et écarts de données, puis rejouer les scénarios concernés. Vérifier également les dossiers historiques en mode avancé.
4. Finaliser la procédure d’installation, de récupération et de mise à jour. Le [guide de démarrage](recette_beta/GUIDE_DEMARRAGE.md) est une première base à vérifier sur les appareils.
5. Faire valider la fiche de recette par le propriétaire pilote. Diffuser uniquement les plateformes réceptionnées.

## 9. Organisation du pilote

Proposition de deux à trois quincailleries pendant deux semaines. Définir avec chaque commerce le système faisant foi pendant les essais. Présenter le parcours, importer un petit échantillon et contrôler les premiers totaux.

Pour chaque retour, relever la date, la version, l’opération, le résultat attendu, le résultat constaté et l’impact. Classer les retours en blocage, erreur de calcul, difficulté d’usage ou demande de fonction. Éviter les données personnelles et commerciales inutiles. En fin de pilote, consigner les incidents restants et la décision de poursuivre, prolonger ou suspendre.

## 10. Hors périmètre et décisions ultérieures

Les chantiers, lots, séries, réservations, tarifs multiples, transferts et paiements avancés sont conservés pour les besoins futurs. Les devis et livraisons avancées sont hors parcours principal. La synchronisation multi-appareils est un pilote séparé. La comptabilité complète, les RH, la paie, la production et l’IA nécessitent des décisions et cahiers des charges distincts.

Le choix de la plateforme principale, la devise, les besoins de crédit et d’unités, ainsi que les mentions des documents commerciaux restent à confirmer avant diffusion. La livraison commerciale réelle dépend aussi de la validation locale des obligations fiscales et comptables.

## 11. Critère de sortie

La bêta peut être proposée aux pilotes lorsque tous les essais applicables réussissent sur chaque plateforme annoncée, que les écarts de stock et de caisse sont expliqués, que la restauration est démontrée et que le propriétaire pilote valide la fiche. À ce jour, cette réception reste ouverte.
