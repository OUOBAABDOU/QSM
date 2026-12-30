# Adaptation USMS V2.1

Le cahier des charges V2.0 et son avenant V2.1 constituent la référence. L’avenant prévaut pour les petits commerces et les modes d’interface. Ce document décrit l’état du dépôt et les écarts restant à traiter. Il ne vaut pas procès-verbal de recette.

## Socle livré

- Le premier démarrage recueille le nom de l’activité, la devise, la langue et un profil métier facultatif. Aucun numéro fiscal ou d’immatriculation n’est requis. Les profils proposent des catégories modifiables.
- Le mode simplifié présente les actions Vendre, Ajouter un produit, Approvisionner et Voir ma journée. L’accueil affiche les indicateurs accessibles au rôle, dont les alertes de stock et le solde théorique des espèces lorsqu’une caisse est ouverte.
- La préférence de mode est propre à l’utilisateur. Les deux modes utilisent les mêmes données SQLite, identifiants, contrôles d’accès et journaux. Les installations existantes conservent le mode avancé jusqu’au changement explicite.
- Les paramètres de profil et la visibilité des entrées avancées sont administrables. La visibilité des menus ne modifie pas les permissions. Les droits sont contrôlés lors des opérations.
- Le résumé journalier sépare ventes, encaissements, remboursements et dépenses payées. Sa copie est soumise au droit d’export.
- La base SQLite 32 conserve le coût du catalogue à la validation des ventes locales. Le rapport financier estime la marge avant taxes et retours lorsque toutes les lignes disposent d’un coût. Les ventes anciennes et les lignes synchronisées sans coût restent signalées comme incomplètes.
- Les dépenses personnelles sont identifiées séparément dans le rapport. Les dépenses antérieures à la migration sont classées dans l’activité.
- Les documents commerciaux peuvent être partagés en PDF avec la feuille de partage Android. Sur les autres plateformes, le résumé textuel est copié dans le presse-papiers; l’enregistrement PDF reste disponible.
- Le mode simplifié propose un accès direct à la sauvegarde et à la restauration chiffrées guidées.
- Le propriétaire du pilote serveur peut révoquer ses autres sessions via `/api/v1/auth/logout-others`. La session utilisée pour l’appel reste active.
- Le pilote PostgreSQL expose les paramètres d’installation et la préférence d’interface sous `/api/v1/settings/installation` et `/api/v1/settings/interface`. Une migration ajoute les tables correspondantes. Les réglages du pilote et ceux de SQLite restent indépendants.

## Couverture fonctionnelle

| Domaine | État dans le dépôt | Travail restant |
| --- | --- | --- |
| Catalogue et tarifs | Partiel, produits, catégories, unités, tarifs et recherche | Variantes complètes, conversions configurables et champs métier personnalisés |
| Stocks | Partiel, mouvements, seuils, réservations, transferts et inventaires | Recette exhaustive des lots, séries, quarantaine et règles d’approbation |
| Achats et ventes | Partiel, réceptions, devis, commandes, POS, crédit et retours | CRM complet, fidélité, promotions et règles avancées de marge |
| Caisse et paiements | Partiel, sessions, paiements mixtes, dépenses personnelles séparées et clôture | Rapprochement bancaire et intégrations contractuelles Mobile Money |
| Rapports | Partiel, rapport journalier et marge locale estimée avec retours datés du jour | Marge serveur, rapports planifiés et indicateurs consolidés |
| Hors ligne | Partiel, SQLite et pilote de synchronisation avec opérations identifiées | Recette sur plusieurs appareils, reprise après coupure, supervision des conflits et politique de quotas validée |
| Sécurité | Partiel, sessions, permissions, révocation et audit local et pilote | MFA, périmètres multisites complets, durcissement et supervision en production |
| Sauvegardes | Partiel, sauvegarde locale chiffrée et tests de restauration | Sauvegardes serveur et fichiers, politique de rétention, objectifs de reprise et exercices documentés |
| Comptabilité et trésorerie | Caisse et suivi des soldes disponibles | Journaux comptables, écritures, périodes, référentiel OHADA et validation locale |
| Production et logistique | Flux de stock et livraisons partiellement disponibles | Nomenclatures, ordres, coûts, traçabilité de fabrication, transport et tournées |
| RH, projets et maintenance | Couverture cible à développer | Contrats, présences, congés, projets, actifs, interventions et paie réglementée |
| Qualité, documents et extensions | Documents commerciaux et exports existants | Contrôles qualité, quarantaines, GED versionnée, workflows et extensions sectorielles |
| Automatisation et IA | Cible non livrée | Moteur de règles, assistant avec contrôle des droits et validation des actions sensibles |

## Architecture et plateformes

Le client existant est Flutter pour Windows et Android avec SQLite. Le serveur existant utilise FastAPI, SQLAlchemy et PostgreSQL. Le demandeur a confirmé le maintien de ce socle : l’API et ses migrations PostgreSQL existent déjà, ce qui évite de réécrire les routes et de migrer les données uniquement pour changer de framework. Le cahier des charges nomme Django REST Framework; la confirmation du demandeur est documentée comme choix de projet, et la fiche d’architecture conserve un espace pour consigner l’approbation formelle du responsable. Voir [la décision d’architecture API](DECISION_ARCHITECTURE_API.md). Les clients Web/PWA et iOS nécessitent une implémentation et une recette dédiées. Les préférences de langue ajoutées couvrent les nouveaux écrans simplifiés. La traduction intégrale reste à faire.

Les options de navigation ne constituent pas un système de licences ou d’activation des règles métier. Une activation serveur par installation et des contrôles sur chaque objet restent nécessaires pour une livraison multisite. Les déploiements clients indépendants et leurs procédures doivent être validés avant mise en production.

## Recette et priorités

| Scénarios du cahier des charges | Vérification disponible ou nécessaire |
| --- | --- |
| AT-01 à AT-04 | Tests locaux existants de réception, vente, transfert et inventaire. Compléter la recette des approbations et des cas de concurrence. |
| AT-05 | Tests de permissions locaux et API. Vérifier les périmètres de chaque futur module. |
| AT-06 à AT-08 | Tests existants d’idempotence et de conflits. Une campagne avec coupures réelles et deux appareils reste nécessaire. |
| AT-09 | Test local de sauvegarde et restauration. Ajouter une restauration PostgreSQL et des fichiers sur une installation séparée. |
| AT-10 et AT-11 | À réaliser avec l’assistant IA et le module de production. |
| V2.1, critères 1 à 8 | Tests du profil sans identifiant légal, du changement de mode, des droits et du calcul crédit/encaissement. Compléter le partage natif, la recette hors ligne et les parcours sur appareils. |

### Ordre de réalisation

1. Terminer P1 avec recette sur appareils, partage des PDF selon la plateforme, unités et coûts historisés sur les appareils associés.
2. Consolider P2 avec les achats, retours, inventaires, crédits, exports, marge côté serveur et rapports enrichis.
3. Consigner l’approbation formelle du maintien de FastAPI, puis décider du calendrier des plateformes Web et iOS et réaliser P3 par modules.
4. Valider les règles fiscales, comptables, de protection des données et de paiement dans le pays de déploiement avec les responsables compétents.
5. Produire les dossiers d’architecture, guides d’exploitation, résultats de recette et procédures de retour arrière avant livraison.

## Vérification locale

Depuis `QSM_Prototype`, lancer `flutter analyze` puis `flutter test --no-pub`. Depuis `backend`, configurer une base PostgreSQL de test dédiée via `QSM_TEST_DATABASE_URL`, puis lancer `python -m pytest`. Les tests ne remplacent pas une recette matérielle Android, Windows, iOS et Web.

Dernier contrôle : les 72 tests Flutter ont réussi après l’ajout des fontes Roboto; les 21 tests backend ont aussi réussi sur une base PostgreSQL temporaire isolée. `dart analyze` s’est terminé sans erreur, avec 184 informations de style ou de dépréciation. La migration SQLite de version 31 à 32 a été couverte.

Le préchargement Android a téléchargé les moteurs nécessaires et Gradle a ensuite construit l’APK debug avec succès. Fichier produit : `QSM_Prototype/build/app/outputs/flutter-apk/app-debug.apk` (190 784 379 octets). Le code de partage PDF Android compile et utilise `FileProvider` avec accès en lecture limité au cache. Les PDF embarquent Roboto sous licence Apache 2.0 pour afficher les accents.

ADB ne détecte actuellement aucun téléphone ni émulateur connecté. Le partage natif reste donc à essayer sur appareil; la compilation et les tests automatisés sont verts.
