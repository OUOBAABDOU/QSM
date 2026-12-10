# Architecture UI Flutter de QSM

La structure reprend le logo hexagonal déjà utilisé par QSM, la barre latérale marine du visuel Windows et la navigation inférieure du visuel Android. L’accueil ouvre le catalogue. Le module **Rapports** affiche les indicateurs calculés à partir de la base SQLite du poste.

## Organisation du code

```text
lib/
  main.dart                          Thème, langue, session et accueil
  core/
    theme/                           Palette et ThemeData Material 3
    format/                          Formatage entier des montants
  shared/widgets/                    Structure adaptative, cartes, badges, confirmation
  features/
    dashboard/presentation/          Indicateurs lisibles dérivés de DashboardReport
  screens/                           Parcours existants, dont HomeScreen et ReportsScreen
  widgets/                           SessionScope, WorkflowPage et formulaires actuels
  reporting/                         Calcul des rapports et interface de lecture
  data/                              SQLite, droits et transactions métier
```

À mesure que les écrans évoluent, regrouper leur présentation dans `features/catalogue/`, `features/stock/`, `features/pos/`, `features/cash/`, `features/deliveries/` et `features/sync/`. Dans une feature, placer les vues et leurs modèles d’affichage dans `presentation/`. Ajouter un dossier `application/` quand plusieurs écrans partagent un flux, par exemple le panier, le paiement et le ticket POS.

Les widgets partagés reçoivent des libellés, des valeurs et des fonctions de rappel. Les écrans construisent leur état d’affichage à partir des dépôts. Le tableau de bord en donne un exemple avec la chaîne `DashboardService → DashboardReport → DashboardMetric → QsmStatCard`. Cette frontière permet de brancher des requêtes Drift observables par la suite sur la même interface de lecture. La persistance actuelle utilise `sqflite`.

## Thème Material 3

| Usage | Couleur | Application |
| --- | --- | --- |
| Structure et action principale | `#0B2545` | Barre latérale, titres et boutons principaux |
| Accent de marque | `#10B981` | Coche du logo et éléments visuels de validation |
| Fond et carte | `#F8FAFC` et `#FFFFFF` | Pages et surfaces |
| Bordure de surface | `#E2E8F0` | Cartes, séparateurs et entêtes |
| Texte et libellés secondaires | `#0F172A` et `#475569` | Texte métier et contexte |
| Contour des champs | `#64748B` | Champs actifs, avec contour marine renforcé au focus |
| Validation, vigilance, alerte | `#065F46`, `#92400E`, `#991B1B` | Texte et icône sur un fond clair dédié |

Le thème reprend la typographie Material de la plateforme. Il définit les cartes, champs, boutons, dialogues, tableaux, menus de navigation et notifications. Les boutons ont une cible minimale de 48 dp. Les statuts associent une icône et un libellé, avec un contraste de texte d’au moins 4,5 pour 1 entre les couleurs prévues. Les composants laissent les libellés revenir à la ligne lorsque l’espace utile diminue.

La langue par défaut est le français du Burkina Faso, y compris pour les composants Material. Les cartes et les rapports utilisent les centièmes entiers stockés par QSM. `QsmMoneyFormatter.formatMinor(245000000)` affiche **2 450 000 FCFA** et `formatMinor(-1234550)` affiche **−12 345,50 FCFA**. Le formatage utilise les chiffres de l’entier avec un séparateur de milliers et une virgule décimale.

## Navigation adaptative

| Largeur utile | Structure | Interaction |
| --- | --- | --- |
| Moins de 600 dp | `NavigationBar` et feuille **Menu** pour les modules supplémentaires | Accueil, Stocks, Ventes et Livraisons selon les droits |
| 600 à 1 023 dp | Barre latérale compacte et défilante | Libellés accessibles au clavier et à la souris |
| Dès 1 024 dp | Barre latérale marine déployée | Modules nommés et contenu métier de pleine largeur |

`AdaptiveScaffold` reçoit des `QsmDestination` identifiées par des clés stables. L’accueil lui transmet les modules autorisés et ouvre les routes Flutter correspondantes. Le retour d’un module rend la main à l’accueil. Sous Windows, **Ctrl+K** donne le focus à la recherche du catalogue. Un lecteur fonctionnant comme clavier peut renseigner ce même champ. Sur Android, l’icône de scan du catalogue utilise le lecteur caméra existant.

Dans une future feature montée directement dans le corps du scaffold, conserver l’identifiant du module sélectionné dans l’état du shell. Fournir une liste filtrée par les permissions de session et remapper la sélection vers une destination autorisée lorsque les droits changent. Un onglet ou un raccourci déclenche la même commande et les mêmes vérifications.

## État, lecture locale et synchronisation

- **Lecture d’un écran.** `WorkflowPage` porte la requête asynchrone et l’action de rafraîchissement. Le dépôt renvoie les données et les droits utiles. Le modèle d’affichage contient les filtres, les valeurs disponibles et les informations de provenance. Pour un écran qui s’actualise en continu, dériver un état à partir du filtre courant et de la lecture surveillée, puis libérer l’abonnement à la fermeture de l’écran.
- **Modification.** Garder le brouillon dans un état local typé, par exemple un `ValueNotifier` pour un panier. À la validation, vérifier la permission et les contraintes métier dans le dépôt. Confirmer explicitement les actions sensibles, bloquer une deuxième validation pendant l’écriture, puis recharger le résultat local.
- **Provenance.** `QsmDataScopeBadge.local()` indique **Données de ce poste**. `QsmDataScopeBadge.consolidated(asOf: ...)` affiche l’heure du dernier instantané consolidé. Un rapport change de source avec le filtre de provenance et conserve l’horodatage de la vue sélectionnée.
- **Connexion et état d’une opération.** `SyncStatusBadge.connection(...)` affiche la disponibilité du LAN ou du Cloud. `SyncStatusBadge.operation(...)` représente l’état persistant d’une opération. Les deux badges peuvent coexister. Dans l’application actuelle, les rapports affichent leur provenance locale et les états synchronisés seront alimentés par le service de synchronisation.

| Badge | Source de vérité | Parcours |
| --- | --- | --- |
| **Hors ligne** | État de connexion | Les lectures et écritures autorisées utilisent la base locale |
| **En attente sync** | Opération locale présente dans la file d’envoi | Détail de l’opération, de l’emplacement et du dernier essai |
| **Synchronisé** | Accusé de réception persisté | Date de réception et référence de l’opération |
| **Conflit à valider** | Opération enregistrée dans la file des conflits | Comparaison de la version locale et de la version reçue, motif et validation autorisée |

Pour une divergence de stock ou de paiement, présenter le journal des opérations et permettre une correction justifiée et auditée. Pour un champ descriptif, afficher les valeurs côte à côte, l’auteur, la date et la source. Le gestionnaire habilité confirme une résolution explicite avec le motif. L’état **Synchronisé** suit l’acquittement de cette décision.

## Parcours cibles par module

| Module | Android | Windows |
| --- | --- | --- |
| Rapports | Cartes sur une colonne, période et emplacement accessibles en tête | Cartes en grille, filtres, alertes de stock et journal |
| Catalogue et stock | Recherche, scan caméra, quantités physique, réservée et disponible dans la fiche | Tri et filtres sur référence, emplacement, état et familles. Lots et séries dans un panneau de détail |
| POS et caisse | Recherche ou scan, panier récapitulatif et confirmation du montant à encaisser | Recherche au clavier, panier côte à côte, commande de paiement et accès au ticket PDF |
| Transferts et inventaires | Listes par emplacement et saisie du comptage | Tableau des brouillons, expéditions et réceptions partielles, avec motif pour les écarts |
| Livraisons | Colis restants, statut terrain et justificatif local dans le parcours cible | Suivi par chantier, livreur, état et date |
| Synchronisation | Badge de connexion et liste des opérations à vérifier | File d’opérations, filtres, comparaison des versions et journal de décision |

Pour le POS, utiliser un modèle de panier avec quantités, conversions, prix entiers, client et chantier. Présenter le total, les paiements saisis et le reste à régler dans le formulaire final. Vérifier les droits distincts pour le crédit et les remises. Relier l’impression Windows au document PDF généré et au dialogue d’impression du système. Pour la livraison, conserver le justificatif et l’état d’envoi séparément, et exposer leur provenance depuis la fiche.

## Rôles et confirmations

`SessionScope` fournit les permissions effectives. Les codes de permission pilotent les destinations et les actions. Le dépôt revérifie les droits avant l’écriture et l’audit conserve la référence de l’opération.

| Profil | Exemple de projection |
| --- | --- |
| Boss | Pilotage, accès financiers, gestion des comptes et décisions autorisées |
| Gestionnaire | Achats, stock et supervision selon les droits délégués |
| Vendeur ou caissier | Vente, encaissement, accès au crédit et à la remise selon les autorisations |
| Magasinier | Catalogue, stock, transferts et comptages |
| Livreur | Suivi et mise à jour des livraisons autorisées |
| Administrateur technique | Diagnostic et configuration technique à exposer avec des droits dédiés dans le rôle cible |

`showQsmConfirmation` affiche l’objet concerné, la conséquence et un verbe précis sur le bouton. Le focus initial se trouve sur **Annuler**. L’appelant exécute sa commande après confirmation et traite les erreurs du dépôt. Pour une clôture de caisse ou un ajustement, indiquer le montant ou la quantité, l’emplacement et le motif demandé par le parcours.

## Points de raccordement

- [Thème Material 3](../lib/core/theme/qsm_theme.dart)
- [Accueil adaptatif](../lib/screens/home_screen.dart)
- [Composant de navigation](../lib/shared/widgets/adaptive_scaffold.dart)
- [Cartes du tableau de bord](../lib/features/dashboard/presentation/dashboard_metrics.dart)
- [Badges de provenance et de synchronisation](../lib/shared/widgets/sync_status_badge.dart)
- [Confirmation explicite](../lib/shared/widgets/qsm_confirmation_dialog.dart)

Deux exemples d’utilisation des badges avec une opération connue et un instantané déjà récupéré.

```dart
const SyncStatusBadge.operation(QsmSyncStatus.pending)
QsmDataScopeBadge.consolidated(asOf: lastSnapshotAt)
```

Les tests de widgets exercent les tailles téléphone et Windows sur le PC. La commande `flutter test --no-pub` les lance avec les dépendances du projet déjà résolues.
