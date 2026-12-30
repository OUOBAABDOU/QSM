# Cahier des charges QSM par sprint

## 1. Vision et périmètre

Quincaillerie Stock Manager (QSM) aide un commerçant à suivre ses articles, achats, ventes, crédits et espèces. La priorité est un fonctionnement fiable au comptoir, y compris sans connexion. Le propriétaire doit pouvoir expliquer chaque variation de stock et de caisse.

Ce document propose un découpage de réalisation et de réception pour le dépôt QSM existant. Il complète la [réception bêta Commerce](CAHIER_DES_CHARGES_BETA_COMMERCE.md), la [feuille de route](FEUILLE_DE_ROUTE_QSM.md) et le [suivi USMS V2.1](USMS_V2_1_ADAPTATION.md). Le cahier USMS et son avenant restent les références contractuelles indiquées par le projet. Le présent document ne constitue pas une preuve de réalisation.

**Hypothèses de planification** — commerce de quincaillerie, une boutique et un poste principal pour la bêta, Android et Windows, interface française, devise configurable. Les durées proposées sont de deux semaines par sprint et doivent être ajustées à la capacité de l’équipe. Plusieurs fonctions sont déjà présentes dans le dépôt. Chaque sprint commence par vérifier leur couverture et ne développe que les écarts.

## 2. Personnalisation par activité

Le détail du module figure dans le [cahier technique](CAHIER_DES_CHARGES_CONFIGURATION_METIER_QSM.md). Une [présentation simplifiée](CAHIER_DES_CHARGES_SIMPLIFIE_CONFIGURATION_QSM.md) permet de recueillir les besoins du commerçant.

QSM doit proposer un socle commun de gestion de stock configurable pour plusieurs activités. Au démarrage, le propriétaire peut choisir un profil métier ou « Autre activité ». Les profils proposent des catégories, unités et options adaptées. Le propriétaire peut modifier ces valeurs selon ses droits. La quincaillerie reste le profil pilote.

Les profils supplémentaires proposés pour validation sont l’alimentation, le vêtement et l’électronique. Les fonctions sectorielles telles que les variantes, lots, péremptions et séries sont activées uniquement lorsque leur gestion est disponible et réceptionnée. Une activité réglementée exige une analyse dédiée avant toute utilisation.

Le profil configure les valeurs proposées et la visibilité des modules disponibles. Il ne confère aucune permission. Changer de profil ne supprime ni ne convertit les données existantes. Présenter un aperçu des changements et conserver l’accès aux opérations nécessaires sur les dossiers existants. Les champs personnalisés avancés, tableaux de bord et modèles de documents sont planifiés selon les besoins validés.

| Sprint | Exigence de personnalisation et acceptation |
| --- | --- |
| 0 | Recenser les activités pilotes et leurs écarts de catégories, unités, prix et flux. Valider la liste des profils retenus. |
| 1 | Choisir un profil ou « Autre activité », proposer des valeurs modifiables et conserver la préférence. Vérifier un changement de profil sans perte de données ni changement de droits. |
| 2 | Configurer unités, conversions et seuils par produit. Vérifier des articles à la pièce et au poids selon la précision retenue. |
| 3 | Adapter les unités d’achat et les conditionnements aux fournisseurs. Vérifier les quantités reçues. |
| 4 | Définir les tarifs disponibles selon l’activité. Préserver les prix historiques après changement de tarif. |
| 5 | Personnaliser identité et coordonnées des documents. Vérifier les mentions et montants sur PDF. |
| 6 | Tester le profil quincaillerie et un second profil configuré sur données fictives. Consigner les fonctions non disponibles. |
| 10 à 12 | Étudier variantes, lots, séries et péremptions selon le secteur. Définir leurs règles et leur recette avant activation. |

## 3. Acteurs et droits

| Acteur | Responsabilités |
| --- | --- |
| Propriétaire / administrateur | Configure le commerce, gère les accès, consulte les résultats, autorise les corrections et organise les sauvegardes. |
| Vendeur | Recherche les articles, vend, encaisse et remet les documents autorisés. |
| Responsable stock | Réceptionne, compte et propose les ajustements de stock. |
| Responsable de réception | Valide les scénarios, les écarts et la décision de mise en service. |

Les droits sont contrôlés à l’exécution des opérations. Un menu masqué ne retire pas à lui seul une permission. Une même personne peut cumuler plusieurs rôles.

## 4. Architecture et contraintes

- Client Flutter Android et Windows, base SQLite locale et migrations versionnées.
- Pilote connecté FastAPI, SQLAlchemy, Alembic et PostgreSQL. Le maintien de FastAPI est confirmé dans la [décision d’architecture](DECISION_ARCHITECTURE_API.md), dont la validation formelle reste à consigner.
- Les modes simplifié et avancé partagent les données et les contrôles d’accès.
- Les opérations locales essentielles fonctionnent sans réseau. La synchronisation entre appareils fait l’objet d’une réception séparée.
- Les documents et exports doivent respecter les permissions. Les obligations fiscales, comptables et de protection des données sont à valider dans le pays de déploiement avant commercialisation.

## 5. Règles de gestion communes

| ID | Règle |
| --- | --- |
| RG01 | Une référence produit est unique dans le périmètre du commerce. Une référence archivée reste liée à son historique. |
| RG02 | Toute variation de stock crée un mouvement daté, référencé et attribué à un utilisateur. Les corrections passent par un mouvement compensatoire. |
| RG03 | Une vente validée diminue le stock une seule fois. Une réception augmente le stock des quantités réellement reçues une seule fois. |
| RG04 | Les quantités sont converties dans l’unité de stock. Par exemple, 2 cartons de 20 pièces ajoutent 40 pièces. Les conversions doivent être définies et positives. |
| RG05 | Le stock disponible tient compte des réservations lorsqu’elles sont activées. En mode simple, une sortie dépassant le disponible est refusée. Toute exception exige une règle et une autorisation explicites. |
| RG06 | Une vente à crédit exige un client. Un règlement réduit sa dette et alimente les encaissements à sa date, sans créer une nouvelle vente. |
| RG07 | Un retour est lié à la vente d’origine et ne dépasse pas la quantité encore retournable. Le remboursement et la remise en stock sont enregistrés selon l’opération réelle. |
| RG08 | La caisse distingue ventes, encaissements, remboursements et dépenses. Le solde théorique en espèces tient compte du fonds initial et des seuls flux en espèces. |
| RG09 | Une pièce validée conserve ses montants et coûts historiques. Une correction doit laisser une trace et préserver les références. |
| RG10 | Les opérations liées de stock, vente et paiement sont atomiques dans leur base. Une nouvelle tentative ne doit pas dupliquer une opération déjà validée. |
| RG11 | Les montants sont calculés avec une précision décimale adaptée à la devise et une règle d’arrondi documentée. Les totaux affichés et imprimés doivent correspondre. |
| RG12 | Les sauvegardes sont chiffrées, la phrase secrète est conservée séparément et la restauration est vérifiée sur une copie de test. |

## 6. Backlog et sprints

Les sprints 0 à 6 couvrent la bêta locale. Les sprints 7 à 9 préparent une version commerciale et le pilote connecté. Les sprints 10 à 12 sont conditionnels et sont engagés après validation du besoin. Les numéros indiquent l’ordre proposé, sans imposer de réécriture des modules existants.

### Sprint 0 — Cadrage et état des lieux

**Objectif** — établir une base de réception reproductible.

- Inventorier les écrans, routes, migrations, tests et écarts avec USMS V2.1.
- Identifier les versions Android et Windows, la plateforme pilote, la devise et les parcours retenus.
- Préparer une base de démonstration, les fichiers d’import et la matrice de recette.

**Acceptation** — chaque exigence possède un état vérifié, une preuve ou une action restante. Les versions et données de test sont identifiées.

### Sprint 1 — Configuration, accès et catalogue

**Objectif** — préparer un commerce et ses articles.

- Configurer nom, devise, langue et profil facultatif au premier démarrage.
- Créer, rechercher, modifier et archiver produits et catégories. Gérer référence, code-barres, unité, prix, coût et seuil.
- Vérifier connexion, rôles, permissions et préférence d’interface.

**Acceptation** — le profil persiste après redémarrage, les doublons sont refusés et un vendeur sans droit ne peut pas modifier les paramètres protégés.

### Sprint 2 — Stock et import initial

**Objectif** — obtenir un stock fiable et traçable.

- Importer produits, contacts et stock depuis CSV ou Excel avec aperçu et erreurs par ligne.
- Enregistrer stock initial, entrées, sorties et motifs. Afficher quantité et historique.
- Réaliser un inventaire avec quantité théorique, comptage physique et écart. Faire approuver l’ajustement par un utilisateur autorisé et générer le mouvement correspondant. Signaler les mouvements intervenus pendant le comptage pour éviter une correction sur une base périmée.
- Vérifier conversions carton/pièce, seuils et protection contre les sorties excessives.

**Acceptation** — un fichier de 100 articles avec une ligne invalide est signalé avant validation. Après correction, les quantités sont conformes. Une réception de 2 cartons de 20 ajoute exactement 40 pièces. Un comptage de 8 pour un stock théorique de 10 produit un ajustement de −2 après validation, sans effacer l’historique.

### Sprint 3 — Achats et réceptions

**Objectif** — suivre les approvisionnements fournisseurs.

- Gérer les fournisseurs et commandes d’achat.
- Réceptionner totalement ou partiellement et conserver le reste à recevoir.
- Lier chaque réception aux mouvements et empêcher une double validation.

**Acceptation** — pour une commande de 40 pièces, une réception de 25 laisse 15 à recevoir. Une nouvelle tentative de la même réception ne change pas le stock.

### Sprint 4 — Vente et crédit

**Objectif** — réaliser une vente au comptoir avec des totaux fiables.

- Rechercher ou scanner les articles, modifier les quantités autorisées et calculer le total.
- Valider la vente, mettre à jour le stock et produire une référence unique.
- Gérer vente au comptant, crédit client, règlement partiel et solde restant.

**Acceptation** — une vente de 3 pièces réduit le stock de 3. Une vente à crédit de 100 réglée à hauteur de 40 laisse 60 dus et crée un seul encaissement de 40.

### Sprint 5 — Caisse, retours et documents

**Objectif** — clôturer la journée et justifier les écarts.

- Ouvrir et clôturer une session de caisse, saisir dépenses et compter les espèces.
- Enregistrer les retours liés aux ventes, la remise en stock et les remboursements.
- Générer reçus et factures PDF lisibles, avec identité, date, numéro et montants. Vérifier les moyens de partage disponibles sur chaque plateforme.

**Acceptation** — un retour d’une pièce d’une vente de trois ne peut être effectué deux fois au-delà des quantités vendues. La clôture affiche espèces attendues, comptées et écart. Les PDF concordent avec les pièces.

### Sprint 6 — Réception de la bêta locale

**Objectif** — livrer une candidate utilisable par les pilotes.

- Vérifier le tableau de bord du jour, les alertes et la distinction ventes/encaissements/remboursements/dépenses.
- Tester sauvegarde chiffrée et restauration sur un autre poste compatible avec des données de test.
- Exécuter R01 à R13 sur chaque plateforme annoncée, relancer les suites automatisées et corriger les blocages.
- Fournir guide de démarrage, installateurs identifiés, limites connues et fiche de retour.

**Acceptation** — tous les scénarios applicables passent, sans écart inexpliqué de stock ou de caisse. Le responsable pilote consigne sa décision. La restauration est démontrée.

### Sprint 7 — Pilote terrain et stabilisation

**Objectif** — confirmer l’usage réel dans deux à trois quincailleries pendant deux semaines.

- Observer vente, encaissement, retour et sauvegarde en autonomie.
- Enregistrer version, plateforme, résultat attendu et constaté pour chaque incident.
- Corriger les blocages et erreurs de calcul, puis rejouer les scénarios concernés.

**Acceptation** — bilan signé avec incidents résolus ou limites acceptées, procédure de récupération documentée et décision de poursuivre ou prolonger le pilote.

### Sprint 8 — Version commerciale locale

**Objectif** — préparer la distribution stable.

- Consolider avoirs, immutabilité des pièces, conversions et règles de correction.
- Valider les mentions commerciales avec un professionnel local compétent.
- Préparer installateurs, signature selon plateforme, mises à jour, migration, retour arrière documenté et guide.
- Ajouter le journal d’audit et renforcer les accès selon les besoins validés.

**Acceptation** — installation et mise à jour testées sur les plateformes annoncées, historique préservé, documents validés pour le pays ciblé et aucun incident bloquant ouvert.

### Sprint 9 — Pilote connecté et synchronisation

**Objectif** — vérifier les échanges entre deux appareils avant tout déploiement simultané.

- Versionner les contrats API, contrôler les droits côté serveur et tester les migrations PostgreSQL.
- Identifier les opérations, gérer reprises après coupure et doublons, définir la résolution des conflits.
- Tester ventes concurrentes, quotas, supervision, sauvegardes serveur et restauration sur une installation séparée.

**Acceptation** — coupures et reprises réelles sur deux appareils, aucune duplication, conflits visibles et traitables, écarts de stock expliqués. La politique de vente hors ligne en concurrence est approuvée avant activation.

### Sprint 10 — Multi-sites et traçabilité (conditionnel)

**Objectif** — gérer plusieurs dépôts si le besoin est confirmé.

- Ajouter emplacements, transferts avec départ et réception, réservations, droits par site.
- Réceptionner les lots, séries, dates et quarantaines selon les articles concernés.

**Acceptation** — un transfert conserve la quantité totale, distingue stock en transit et stock reçu, et chaque lot ou série est traçable selon les règles retenues.

### Sprint 11 — Analyse et intégrations (conditionnel)

**Objectif** — enrichir le pilotage commercial.

- Consolider valorisation et marge avec coûts historisés et retours datés.
- Ajouter tarifs avancés, rapports consolidés et exports selon les priorités du pilote.
- Étudier les intégrations de paiement et de comptabilité avec leurs contrats et règles locales.

**Acceptation** — rapports rapprochés de jeux chiffrés connus, coûts manquants signalés et accès aux exports contrôlé. Toute intégration externe possède une recette dédiée.

### Sprint 12 — Extensions sectorielles (conditionnel)

**Objectif** — choisir un module selon les besoins et établir son périmètre détaillé.

- Production et nomenclatures, logistique avancée, comptabilité, maintenance ou projets peuvent faire l’objet de lots séparés.
- Web, iOS, automatisation et assistance nécessitent une décision de budget, de sécurité et de recette propre.

**Acceptation** — chaque extension retenue dispose d’exigences, de règles métier et de critères chiffrés approuvés avant développement. Les fonctions hors périmètre restent reportées.

## 7. Écrans attendus

| Écran | Contenu et actions principales |
| --- | --- |
| Accueil | Vendre, ajouter un produit, approvisionner, voir la journée, alertes selon les droits. |
| Catalogue | Recherche, filtres, fiche article, création, modification, archivage et import. |
| Stock | Quantités, seuils, mouvements, comptages et ajustements autorisés. |
| Achats | Fournisseurs, commandes, réceptions et quantités restantes. |
| Vente | Panier, quantités, total, paiement, client pour crédit et justificatif. |
| Caisse | Session, mouvements d’espèces, dépenses et clôture. |
| Clients | Historique, dettes et règlements. |
| Rapports | Synthèse quotidienne, mouvements, ventes et exports autorisés. |
| Paramètres | Profil, utilisateurs, rôles, sauvegarde et restauration. |

Les écrans avancés sont accessibles selon les droits et le mode choisi. Les données existantes doivent rester consultables lors d’un changement de mode.

## 8. Données et relations minimales

| Entité | Données principales et liens |
| --- | --- |
| Commerce, utilisateur, rôle | Paramètres, identité, permissions, préférence d’interface. |
| Produit, catégorie, unité | Référence, code-barres, prix, coût, seuil, conversion et état. |
| Stock, mouvement | Produit, emplacement, quantité, sens, date, motif, source et opérateur. |
| Fournisseur, achat, réception | Coordonnées utiles, lignes, quantités commandées et reçues. |
| Client, vente, ligne de vente | Client éventuel, référence, article, quantité, prix et coût historisés. |
| Paiement, caisse, dépense | Montant, mode, date, session et pièce liée. |
| Retour | Vente et ligne d’origine, quantité, montant, état de remise en stock. |
| Inventaire, ligne | Quantité théorique, comptage, écart, validation et mouvement correctif. |
| Journal d’audit | Acteur, action, date, objet et référence de l’opération. |

Le schéma physique existant fait foi pour l’implémentation. Prévoir contraintes d’unicité, intégrité référentielle, migrations testées et conservation des pièces historiques.

## 9. Exigences non fonctionnelles

- **Fiabilité** — transactions cohérentes, reprise après fermeture et absence de doublons lors des nouvelles tentatives.
- **Sécurité** — accès par rôle, contrôle côté serveur pour les opérations connectées, protection des secrets et audit des actions sensibles.
- **Ergonomie** — libellés français compréhensibles, erreurs actionnables et parcours de vente utilisable au comptoir.
- **Performance** — mesurer recherche et validation sur un catalogue représentatif du pilote. Fixer les seuils chiffrés au sprint 0 selon les appareils et volumes retenus.
- **Maintenabilité** — tests métier automatisés, migrations versionnées, documentation d’installation et procédure de restauration.
- **Compatibilité** — tester séparément chaque version Android et Windows annoncée, y compris PDF et partage disponible.

## 10. Recette et critères de livraison

| Test | Vérification |
| --- | --- |
| R01–R03 | Installation, import avec erreur, stock initial. |
| R04–R05 | Réception carton/pièce, vente comptant et mise à jour du stock. |
| R06–R08 | Crédit et règlement partiel, retour, clôture de caisse. |
| R09–R10 | PDF corrects et synthèse journalière distincte des encaissements. |
| R11–R13 | Restauration, persistance au redémarrage, vente autonome par un commerçant. |

La [fiche de recette détaillée](recette_beta/RECETTE_DEMARRAGE.md) précise les scénarios. Pour chaque essai, noter version, appareil, date, opérateur, résultat attendu, résultat constaté et preuve. Ajouter les tests d’inventaire avec écart, de permissions et de double validation. Classer les défauts en bloquants, erreurs de calcul, difficultés d’usage et évolutions.

**Définition de terminé** — code ou configuration vérifiés, tests pertinents réussis, données préservées, documentation actualisée et critères du sprint validés. Une livraison ne passe pas si un blocage ou un écart inexpliqué de stock ou de caisse subsiste.

## 11. Organisation et décisions

- En début de sprint, sélectionner les écarts prioritaires et confirmer leur capacité de réalisation.
- En fin de sprint, démontrer les parcours sur données de test et consigner les résultats ainsi que les travaux reportés.
- P0 bloque la livraison. P1 couvre les parcours annoncés avant diffusion aux pilotes. Les évolutions conditionnelles sont arbitrées après retour terrain.
- À confirmer au cadrage, la plateforme principale, la devise, les unités, le crédit, les obligations locales, le volume de catalogue et le responsable de réception.
- Livrables finaux — versions identifiées, sources et migrations, rapports de tests, guide utilisateur, procédure de sauvegarde/restauration, limites connues et décision de mise en service.
