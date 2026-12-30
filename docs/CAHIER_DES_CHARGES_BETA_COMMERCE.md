# QSM — Cahier des charges de la bêta Commerce

## 1. Objet et décision de périmètre

Livrer une version utilisable par une petite quincaillerie pour enregistrer ses achats, ses stocks, ses ventes et sa caisse. La bêta sert à observer les usages réels avant d’étendre le produit. Elle concerne un commerce, un poste principal et un emplacement de stock principal. Android et Windows sont les plateformes existantes. Tester séparément chaque plateforme annoncée comme disponible.

Ce document définit une proposition de réception pour les commerçants pilotes. Il ne remplace pas le cahier des charges USMS V2.1 ni une recette contractuelle complète. Les fonctions existent à des degrés divers selon la documentation du dépôt. Leur présence doit être confirmée par recette.

## 2. Utilisateurs et contexte

- Le propriétaire configure le commerce, consulte les résultats, organise les sauvegardes et traite les corrections.
- Le vendeur recherche un produit, vend, encaisse et remet un justificatif selon ses droits.
- Le responsable de stock réceptionne les achats et réalise les comptages selon l’organisation du commerce.

La première utilisation doit être possible avec un accompagnement initial court. Le fonctionnement local est privilégié pour le pilote. Une utilisation simultanée sur plusieurs appareils ne fait pas partie de cette réception.

## 3. Périmètre fonctionnel

| Référence | Fonction à conserver | Résultat attendu |
| --- | --- | --- |
| F01 | Configuration initiale | Nom du commerce, devise et paramètres utiles enregistrés et retrouvés au redémarrage. |
| F02 | Catalogue | Créer, modifier, rechercher et archiver un produit avec référence unique, unité, prix et seuil de stock. |
| F03 | Import | Importer produits, contacts et stock initial depuis CSV ou Excel après aperçu et correction des erreurs. |
| F04 | Stock | Consulter le disponible et l’historique, enregistrer une entrée ou sortie justifiée et compter le stock. |
| F05 | Achats | Enregistrer un fournisseur et réceptionner une commande entièrement ou partiellement. |
| F06 | Vente rapide | Ajouter des produits, modifier les quantités autorisées, vérifier le total et valider la vente. |
| F07 | Caisse | Ouvrir une session, enregistrer les encaissements et dépenses prises en charge, puis clôturer avec le solde attendu. |
| F08 | Crédit | Identifier le client, suivre le reste à payer et enregistrer un règlement sans compter deux fois la vente. |
| F09 | Retours | Enregistrer un retour lié à la vente, mettre à jour le stock et les montants selon le retour. |
| F10 | Documents | Produire une facture ou un reçu PDF lisible avec numéro, date, identité du commerce et montants. |
| F11 | Journée | Afficher les ventes, encaissements, remboursements, dépenses et alertes de stock avec des libellés distincts. |
| F12 | Sauvegarde | Créer une sauvegarde locale et restaurer une copie sur un poste compatible lors de la recette. |
| F13 | Interface simple | Donner accès directement à vendre, ajouter un produit, approvisionner et voir la journée. |

Les conversions carton/pièce restent disponibles si le commerce vend dans plusieurs unités. Les quantités et prix doivent être cohérents entre réception et vente. Confirmer ce besoin avec le commerce pilote avant la recette.

## 4. Fonctions à masquer ou reporter

| Fonction | Décision pour la bêta | Condition de réexamen |
| --- | --- | --- |
| Chantiers et affectations | Masquer | Demande régulière des quincailleries orientées BTP. |
| Lots, séries, réservations | Masquer dans le mode simple | Besoin de traçabilité ou de réservation confirmé. |
| Transferts entre dépôts | Reporter | Commerce disposant de plusieurs dépôts actifs. |
| Tarifs multiples | Garder un prix par défaut, masquer les options avancées | Vente gros et professionnel fréquente. |
| Devis et livraisons avancés | Reporter du parcours principal | Importance démontrée dans les ventes. |
| Paiements mixtes avancés | Masquer | Besoin fréquent constaté pendant le pilote. |
| Synchronisation multi-appareils | Maintenir comme pilote séparé | Recette dédiée avec plusieurs appareils et coupures réelles. |
| Comptabilité complète, RH, paie, production, IA | Hors bêta | Décision produit et cahier des charges distincts. |
| Web et iOS | Reporter | Demande et budget de réalisation confirmés. |

Conserver le code et les données des fonctions déjà présentes. Vérifier que masquer un menu ne rend pas inaccessible une opération nécessaire à un dossier existant. Prévoir un moyen documenté de revenir au mode avancé pour les utilisateurs concernés.

## 5. Parcours et règles métier

### Démarrage

Le propriétaire renseigne l’identité commerciale et la devise, importe ou crée des articles, puis saisit les quantités initiales. Une erreur d’import doit désigner la ligne et permettre une nouvelle vérification avant enregistrement.

### Approvisionnement

Le responsable enregistre la réception et les quantités réellement reçues. Le stock augmente une seule fois. Une réception partielle laisse un solde à recevoir. Le mouvement reste consultable avec sa date et sa référence.

### Vente et crédit

Le vendeur sélectionne les articles, vérifie le total et valide. Le stock diminue selon les unités vendues. Une vente à crédit exige un client et présente le montant restant. Les règlements ultérieurs diminuent ce reste et alimentent la caisse selon leur date.

### Retour et clôture

Un retour fait référence à une vente et indique les quantités retournées. La remise en stock et le remboursement doivent refléter l’opération réellement effectuée. La clôture présente les espèces attendues et les espèces comptées, avec l’écart constaté.

### Consultation et sauvegarde

Le propriétaire retrouve les opérations du jour et distingue chiffre des ventes et sommes encaissées. Il crée une sauvegarde, conserve sa phrase secrète séparément et vérifie la restauration sur un environnement compatible avec des données de test.

## 6. Travail à terminer avant livraison

| Priorité | Travail | Livrable vérifiable |
| --- | --- | --- |
| P0 | Vérifier ventes, retours, crédits, réceptions, conversions et clôtures | Scénarios exécutés avec résultats attendus et constatés. |
| P0 | Corriger les blocages et écarts de stock ou de montant | Aucun écart inexpliqué dans les scénarios retenus. |
| P0 | Tester sauvegarde et restauration | Données de test retrouvées après restauration sur un poste compatible. |
| P0 | Vérifier installation et usage sur les appareils annoncés | Version identifiée, installation et redémarrage réussis. |
| P1 | Simplifier les menus et libellés français du parcours courant | Un commerçant réalise une vente avec le guide de démarrage. |
| P1 | Vérifier PDF, impression et partage selon la plateforme | Document lisible et méthode de remise documentée. |
| P1 | Préparer guide et collecte des retours | Guide court, fiche de recette et formulaire disponibles. |

P0 bloque la bêta. P1 doit être terminé avant l’envoi aux pilotes pour les parcours annoncés. Ne pas annoncer le partage natif sur une plateforme où il n’a pas été validé.

## 7. Recette d’acceptation

Utiliser une base de démonstration et noter la version, l’appareil, la date, l’opérateur et le résultat de chaque essai.

| Test | Action | Résultat attendu |
| --- | --- | --- |
| R01 | Installer puis démarrer | L’application démarre et enregistre le profil. |
| R02 | Importer 100 produits dont une ligne invalide | Erreur compréhensible avant validation, puis import correct après correction. |
| R03 | Importer le stock initial | Quantités affichées conformes au fichier. |
| R04 | Réceptionner 2 cartons de 20 pièces | Le stock augmente de 40 pièces. |
| R05 | Vendre 3 pièces au comptant | Le stock baisse de 3 et la caisse reçoit le montant payé. |
| R06 | Vendre à crédit puis régler partiellement | Le solde client et les encaissements correspondent aux montants saisis. |
| R07 | Retourner une pièce de la vente | Le stock et le document de retour correspondent à une pièce. |
| R08 | Clôturer la caisse | Solde attendu et écart de comptage calculés correctement. |
| R09 | Produire une facture et un reçu | PDF lisibles avec références et montants corrects. |
| R10 | Consulter la journée | Ventes, encaissements et remboursements sont distingués. |
| R11 | Sauvegarder puis restaurer une copie de test | Produits, stock et opérations sont retrouvés. |
| R12 | Fermer et rouvrir l’application | Les opérations restent consultables. |
| R13 | Faire vendre un commerçant sans assistance permanente | Le parcours est terminé et les difficultés sont notées. |

Critère proposé de passage en bêta — tous les tests applicables réussissent sur chaque plateforme annoncée, aucun blocage des ventes ni écart inexpliqué de stock ou de caisse, restauration démontrée. Consigner les tests non applicables et les limites connues. Le propriétaire pilote valide la fiche de recette.

## 8. Livrables

- Version Android et/ou Windows identifiée et testée, avec instructions d’installation adaptées.
- Guide de démarrage couvrant configuration, import, vente, caisse, retour et sauvegarde.
- Fichier d’exemple de produits et fiche de recette renseignée.
- Liste des limites connues et canal convenu de remontée des problèmes.
- Procédure de récupération des données et consignes de mise à jour documentées.

## 9. Pilote et collecte des retours

Proposition — deux à trois quincailleries pendant deux semaines. Présenter le parcours, importer un petit échantillon et vérifier les premiers totaux avec le commerçant. Définir avec chaque pilote quel système fait foi pendant l’essai afin d’éviter les doubles saisies incohérentes.

Pour chaque retour, noter la date, la version, l’opération, le résultat attendu, le résultat constaté et l’impact. Éviter de joindre des données personnelles ou commerciales inutiles. Distinguer blocage, erreur de calcul, difficulté d’usage et demande de fonction.

Traiter d’abord les blocages et les écarts de données. Regrouper les demandes récurrentes avant de décider de la version suivante. À la fin du pilote, consigner les scénarios réussis, les incidents restants et la décision de poursuivre, prolonger ou suspendre le déploiement.

## 10. Point d’arrêt et décisions restantes

Arrêter l’ajout de modules lorsque les parcours F01 à F13 retenus sont terminés et que la recette passe. Pendant le pilote, limiter les changements aux corrections et améliorations nécessaires aux usages observés.

Avant diffusion, confirmer avec le responsable du pilote la plateforme principale, la devise, le besoin de crédit et de conversions d’unités, ainsi que les mentions locales requises sur les documents commerciaux. Faire valider les obligations fiscales et comptables applicables par un professionnel local avant un usage commercial réel.

## 11. Références du projet

- [État de couverture USMS V2.1](USMS_V2_1_ADAPTATION.md)
- [Guide du projet Flutter](../QSM_Prototype/README.md)
- [Décision d’architecture API](DECISION_ARCHITECTURE_API.md)

Ce document est une proposition de périmètre. Les résultats de recette doivent être renseignés après exécution.
