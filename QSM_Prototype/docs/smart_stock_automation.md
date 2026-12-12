# QSM — Automatisation des ventes et du stock

Le prototype vise **un magasin, une petite équipe et un usage connecté à Internet**. Le point de départ est QSM 1.12, avec son interface Flutter, son catalogue SQLite, le scan Android et le POS local. Le POS valide déjà la vente, la sortie de stock et les paiements dans une transaction avec une clé de rejeu et une trace d’audit. FastAPI et PostgreSQL sont à ajouter au dépôt pour le parcours connecté. [Validation POS](../lib/data/pos_repository.dart) · [Lecteur caméra](../lib/widgets/barcode_scan_button.dart) · [Base locale](../lib/data/app_database.dart)

## Comparaison des possibilités

Enregistrer la vente et mettre à jour le stock **sans ressaisie** est faisable dès le premier prototype. Encaisser **sans caissier** demande aussi de former un panier fiable, de l’associer à une session précise et d’obtenir un paiement confirmé. Les équipements remplissent des fonctions complémentaires.

| Solution | Ce qu’elle automatise | Équipement et conditions | Faisabilité en quincaillerie |
| --- | --- | --- | --- |
| Codes-barres avec la caméra Android ou une douchette | Recherche de la référence, constitution du panier et comptage des scans. QSM enregistre ensuite la vente et le stock à la confirmation. | Smartphone avec caméra ou douchette USB/Bluetooth en mode clavier sur PC. Étiquettes pour les articles dépourvus de code. Un carton peut avoir son propre code et sa conversion en pièces. | **Élevée.** Première étape. Un même code peut représenter plusieurs exemplaires. Le lecteur doit conserver les scans volontaires et gérer un code inconnu ou ambigu. |
| Paiement Mobile Money ou terminal avec API | Confirmation du règlement. Le serveur peut clôturer le panier associé lorsqu’il reçoit une confirmation vérifiée. | Prestataire disposant d’une API ou de notifications serveur pour le commerçant, d’un environnement d’essai et d’une référence par paiement. Terminal selon le prestataire. | **Élevée si le prestataire est compatible.** Le panier existe avant le paiement. Les espèces restent confirmées par la caisse, et la vente à crédit suit les droits métier. |
| Lecteur RFID sur une zone de caisse | Lecture groupée de plusieurs articles ou colis étiquetés, éventuellement sans les scanner un par un. | Lecteur UHF compatible, antenne ou plateau de lecture, étiquettes EPC par article ou colis et étiquettes adaptées au métal pour les références concernées. | **Bonne sur une sélection testée.** Mesurer les articles manqués, les lectures de produits voisins et les doublons. Un code-barres identifie souvent une référence, tandis qu’une étiquette EPC peut identifier un exemplaire. |
| Portique RFID ou caisse autonome | Association d’un passage à un panier et contrôle des articles détectés. Le client peut finaliser son achat sans caissier selon le mode retenu. | Zone de passage délimitée, identification de la session d’achat, lecteur et antennes adaptés, interface ou terminal de paiement et parcours de contrôle en cas d’écart. | **Pilote avancé.** Un portique seul peut détecter un retour, un déplacement ou un article d’un autre panier. Le déclenchement d’une vente repose sur le panier associé et sa confirmation. |
| Caméra fixe avec vision par ordinateur | Suggestions d’articles et de quantités à partir d’images. La caméra peut d’abord lire un code-barres visible. | Caméra fixe, éclairage régulier, fond de prise de vue, photos représentatives des références et calcul local ou service dédié si nécessaire. | **Variable.** Commencer par quelques emballages distincts. Mesurer les confusions sur les références ressemblantes, les produits masqués et les surfaces réfléchissantes. Les détections douteuses vont en contrôle. |
| Balance électronique | Mesure du poids vendu et, pour un vrac homogène, estimation du nombre de pièces après calibration. | Balance avec interface USB ou série compatible, tare connue et poids unitaire testé si le produit est compté à la pièce. | **Bonne pour le vrac adapté.** Le panier indique la référence pesée. Les mélanges de pièces et les écarts de poids demandent une vérification. |
| Caisse tierce déjà équipée | Import direct de ventes terminées si la caisse transmet la référence externe, les lignes, les quantités, l’état du paiement et, si possible, les retours. | API ou export fiable de la caisse, table de correspondance des références et identifiant stable par vente externe. | **À évaluer si une caisse tierce existe.** Un paiement seul ou un total de ticket ne permet pas de reconstituer les articles. Tester le rejeu et les annulations avant le raccordement au stock. |

Le choix **all** signifie que le même service de vente peut recevoir plusieurs moyens de capture et de paiement. L’ordre proposé est **scan et POS QSM**, **paiement connecté**, puis **RFID et balance sur des références pilotes**. La caméra IA et la caisse autonome s’évaluent après mesure des lectures et des erreurs. Pour commencer, un téléphone Android ou un PC avec douchette, un accès Internet et un catalogue d’essai suffisent. L’impression d’étiquettes est utile pour les références auxquelles le magasin attribue son propre code.

## Architecture du prototype Internet

Un service FastAPI expose le catalogue, le stock, les paniers, les ventes et la caisse par HTTPS. PostgreSQL est la référence pour les articles et les ventes du pilote. Flutter réutilise les écrans et le scan de QSM avec un parcours connecté identifiable. Le SQLite de QSM garde son périmètre local pendant le pilote. Le démarrage se fait avec des données de test ou une copie rapprochée du catalogue et du stock. Avant une utilisation réelle du même stock, attribuer toutes ses écritures à une seule base et rapprocher les soldes et les réservations au moment du transfert.

```mermaid
flowchart LR
    Scan["Caméra Android ou douchette"] --> Qsm["QSM Flutter"]
    Qsm -->|"Panier et validation HTTPS"| Api["FastAPI"]
    Equipement["RFID, balance ou caméra fixe"] --> Adaptateur["Adaptateur de capture"]
    Adaptateur -->|"Observations associées au panier"| Api
    Paiement["Prestataire de paiement"] -->|"Confirmation vérifiée"| Api
    Api --> Base[("PostgreSQL")]
    Base -->|"Événements après validation"| Traitement["Traitement des événements"]
    Traitement --> Suite["Reçus, alertes et rapports"]
```

Les équipements additionnels interviennent par étapes. Un lecteur ou une caméra produit une **observation**, avec un identifiant de lecture, la source, l’article probable et le panier concerné. Les opérations financières et de stock passent par la même validation métier. Le rôle de l’opérateur est vérifié côté serveur. Un équipement ajouté dispose de sa propre identité et de droits limités à son usage.

Pour une coupure Internet pendant une vente, l’écran garde le panier et l’identifiant de la demande, indique la vérification en cours, puis recherche le résultat ou rejoue la même demande au retour de la connexion. Une reprise indépendante des écritures hors ligne serait un projet de synchronisation à concevoir ensuite.

## Schéma PostgreSQL proposé

Les identifiants techniques peuvent être des UUID. Toutes les dates métier sont enregistrées en `timestamptz`. Les quantités utilisent `numeric` à une précision validée avec les conversions du magasin. Les montants utilisent des entiers et une échelle explicite. Pour reprendre les centièmes internes de QSM 1.12, **1 000 FCFA = 100 000 centièmes** dans les champs de montant, avec affichage en FCFA. [Format des montants QSM](../lib/core/format/qsm_money_formatter.dart)

| Table du prototype | Champs et relations essentiels | Règles |
| --- | --- | --- |
| `stores`, `locations` | `stores(id, name, currency_code)` et `locations(id, store_id, code, name, active)`. Un magasin possède ses emplacements. | Une seule fiche magasin au démarrage. Code d’emplacement unique dans ce magasin. |
| `users` | `id, store_id, login, password_hash, role, active`. | Comptes locaux au backend avec rôles propriétaire, caissier et magasinier selon le pilote. Identifiant unique par magasin. |
| `products`, `product_codes` | `products(id, store_id, sku, name, stock_unit, retail_amount_minor, minimum_qty, active)`. `product_codes(id, store_id, product_id, code, sold_unit, stock_factor)`. | Une référence SKU unique dans le magasin. Chaque code du pilote résout une seule référence et unité. Relever les codes ambigus avant la reprise des données. Facteur par défaut de 1 pour l’unité de stock. |
| `cash_registers`, `cash_sessions` | `cash_registers(id, store_id, location_id, name, active)`. `cash_sessions(id, register_id, status, opening_minor, opened_by, opened_at, closed_by, closed_at, counted_minor, expected_minor)`. | Une seule session ouverte par caisse. Conserver l’identité des opérateurs et le montant attendu à la clôture. |
| `sales` | `id, store_id, location_id, operator_id, cash_session_id, status, version, total_minor, created_at, confirmed_at`. | États `DRAFT`, `CONFIRMED` et `CANCELLED` pour les brouillons annulés. Gérer les retours par des documents liés. Verrouiller le brouillon à la confirmation. |
| `sale_lines` | `id, sale_id, product_id, entered_qty, entered_unit, stock_factor, stock_qty, unit_price_minor, line_total_minor`. | Quantités et facteur strictement positifs. Figer la conversion et le prix retenus sur le ticket. |
| `payments` | `id, sale_id, method, amount_minor, status, recorded_by, confirmed_at`. | Seuls les règlements confirmés entrent dans le calcul du payé. La caisse physique totalise les espèces. Le premier essai valide un paiement en espèces avec la caisse ouverte. |
| `stock_operations`, `stock_movements` | `stock_operations(id, store_id, kind, sale_id, actor_id, reason, posted_at)`. `stock_movements(id, operation_id, location_id, product_id, sale_line_id, delta_qty)`. | Index unique partiel sur `sale_id` pour les opérations de type `SALE`. Le delta est signé et non nul. Le journal conserve l’historique, y compris les corrections. |
| `stock_balances` | `location_id, product_id, on_hand_qty`. | Clé unique par emplacement et article. Solde physique jamais négatif dans le pilote. La projection est mise à jour dans la transaction qui écrit le mouvement et rapprochée de la somme du journal. |
| `idempotency_keys` | `store_id, operation, request_key, request_hash, actor_id, result, created_at`. | Clé unique par magasin, opération et demande. La répétition doit correspondre à la même opération, aux mêmes paramètres et à un acteur autorisé. Une clé réutilisée avec des paramètres différents donne un conflit. |
| `audit_events`, `outbox_events` | `audit_events(id, action, actor_id, entity_id, occurred_at, metadata)`. `outbox_events(id, event_type, schema_version, aggregate_id, occurred_at, payload, published_at)`. | L’audit et les événements sont enregistrés avec l’opération. Les traitements asynchrones utilisent l’identifiant d’événement pour reconnaître une répétition. |

Les clés étrangères vérifient les liens entre paniers, produits, paiements, mouvements et caisse. La validation vérifie que les références relèvent toutes du magasin et de l’emplacement attendus. Les extensions ajoutent leurs tables par migration.

| Extension | Tables et contraintes |
| --- | --- |
| Règlement asynchrone | `payment_intents(id, sale_id, sale_version, provider, provider_ref, expected_amount_minor, currency_code, status, expires_at)`. Référence unique chez le prestataire. `payment_provider_events(id, provider, provider_event_id, intent_id, received_at, processed_at)`. Un événement traité une fois par prestataire et identifiant. |
| Réservation pour paiement connecté | `stock_reservations(id, sale_line_id, location_id, quantity, status, expires_at)`. Le disponible devient le physique diminué des réservations actives. La validation consomme les réservations liées à la vente. L’expiration et la confirmation vérifient le même état transactionnel. |
| Équipements de capture | `capture_devices(id, store_id, location_id, kind, active)`, `product_tags(id, product_id, epc, stock_factor, active)`, `capture_observations(id, device_id, external_event_id, sale_id, observed_at, payload, status)`. EPC unique par étiquette et identifiant de lecture unique par équipement. Plusieurs lectures du même EPC dans un panier représentent le même exemplaire. |

## Modules FastAPI, endpoints et validation

| Module | Endpoints proposés | Usage |
| --- | --- | --- |
| Comptes et configuration | `POST /api/v1/auth/login` | Authentifier l’opérateur et appliquer les permissions de stock, vente et caisse. |
| Catalogue | `GET /api/v1/products?code=...`, `POST /api/v1/products` | Résoudre un code vers un article, créer les références du pilote avec le bon tarif et la bonne unité. |
| Stock | `GET /api/v1/stock?location_id=...`, `POST /api/v1/stock/adjustments` | Lire les soldes et saisir une ouverture ou une correction motivée. |
| Caisse | `POST /api/v1/cash-sessions`, `POST /api/v1/cash-sessions/{id}/close` | Ouvrir une session, rapprocher les espèces et attribuer la fermeture à son opérateur. |
| Ventes | `POST /api/v1/sales`, `PUT /api/v1/sales/{id}/lines`, `POST /api/v1/sales/{id}/confirm`, `GET /api/v1/sales/{id}` | Créer un brouillon, enregistrer le panier avec sa version, confirmer la vente, puis relire son état ou le ticket. |
| Paiements connectés, ensuite | `POST /api/v1/sales/{id}/payment-intents`, `POST /api/v1/payment-webhooks/{provider}` | Associer un règlement au panier, vérifier l’origine du rappel et rapprocher référence, montant, devise et état. |
| Capture, ensuite | `POST /api/v1/capture/observations` | Associer une lecture RFID, un poids ou une proposition de vision à un panier explicite. Le contrôle des exceptions confirme les références et les quantités incertaines. |

La confirmation vérifie le rôle, l’état et la version du panier, les prix, le paiement et la session de caisse. Dans une même transaction PostgreSQL, elle verrouille la vente et les soldes des références concernées dans un ordre stable, vérifie la quantité disponible, écrit le paiement et les mouvements, met à jour les soldes et conserve l’audit et les événements. Le client transmet une clé `Idempotency-Key` stable dès le premier envoi. Une répétition récupère le même résultat, et la seconde validation d’une vente déjà confirmée ne produit aucune nouvelle sortie.

Les événements proposés sont `sale.confirmed`, `payment.recorded`, `stock.movement_posted` et `stock.threshold_crossed`. Ils sont exploitables une fois la transaction validée. `capture.observed` signale une lecture à traiter et `payment.confirmed` un règlement externe vérifié. Pour ce dernier, réserver le stock avant de lancer le paiement, verrouiller la version du panier et traiter explicitement les notifications tardives ou les réservations expirées. Le paiement externe est rapproché séparément et peut donner lieu à une vérification ou à un remboursement selon le prestataire.

## Ordre de développement dans QSM

Les chemins ci-dessous définissent une proposition d’organisation. Le backend se crée à côté de `QSM_Prototype`. Chaque étape se termine par une recette reproductible.

| Ordre | Fichiers à créer ou modifier | Résultat attendu |
| --- | --- | --- |
| 1 | `backend/pyproject.toml`, `backend/.env.example`, `backend/app/config.py`, `backend/app/db.py`, `backend/app/main.py` | Service FastAPI, configuration PostgreSQL, vérification de disponibilité. |
| 2 | `backend/alembic.ini`, `backend/migrations/env.py`, `backend/app/models.py`, `backend/migrations/versions/0001_prototype.py` | Schéma initial, clés et contraintes, migration reproductible sur une base de test. |
| 3 | `backend/app/api/auth.py`, `backend/app/api/products.py`, `backend/app/api/stock.py`, `backend/app/services/stock.py` | Compte d’essai, quelques articles, conversion d’unités et stock d’ouverture vérifiables. |
| 4 | `backend/app/api/cash.py`, `backend/app/api/sales.py`, `backend/app/services/sales.py`, `backend/app/services/idempotency.py` | Panier, paiement en espèces, validation transactionnelle et rejeu. Événements conservés avec la vente. |
| 5 | `backend/tests/conftest.py`, `backend/tests/test_sales.py`, `backend/tests/test_stock.py` | Tests sur PostgreSQL, notamment deux validations concurrentes, doublon, stock insuffisant et retour en arrière sur erreur. |
| 6 | `QSM_Prototype/lib/core/network/qsm_api_client.dart`, `QSM_Prototype/lib/data/online_sales_repository.dart`, raccordement dans `lib/screens/sales_screen.dart` et `lib/screens/pos_dialogs.dart` | Parcours QSM connecté, avec scan Android réutilisé, saisie par douchette en mode clavier et résultat de validation affiché dans le POS. |
| 7 | `backend/app/api/payments.py`, `backend/app/services/payment_providers.py`, migration réservations/paiements et tests | Un premier prestataire testé, confirmations authentifiées, réservations et traitement des confirmations tardives ou rejouées. |
| 8 | `backend/app/api/capture.py`, `backend/app/services/capture.py`, adaptateur de l’équipement retenu et tests | Capture RFID ou balance sur articles pilotes. Ensuite, ajout d’un adaptateur caméra si les mesures justifient son usage. Les trois utilisent la même validation de vente. |

Le dossier `windows/` apparaît supprimé dans la copie de travail. Git et l’archive QSM 1.12 contiennent les fichiers Windows à récupérer avant la recette PC. Android déclare aujourd’hui Internet dans les manifestes debug et profile. Le futur parcours connecté demande une déclaration dans le manifeste principal pour la version distribuée. [Archive QSM 1.12](../../QSM_1.12_Projet.zip) · [Manifeste Android principal](../android/app/src/main/AndroidManifest.xml)

## Ajouter les autres fonctionnalités

| Fonctionnalité | Raccordement proposé |
| --- | --- |
| Achats et réceptions | Ajouter des commandes et lignes de réception reliées aux fournisseurs. Une réception validée crée un mouvement entrant, contrôle le reliquat et publie `receipt.confirmed`. |
| Retours et avoirs | Relier la ligne de retour à la ligne vendue. Limiter la quantité au reliquat retournable, vérifier l’état de l’article et enregistrer le mouvement inverse et le remboursement autorisé. |
| Crédit et paiements mixtes | Ajouter les références client, plafonds, échéances et règlements partiels. Réutiliser les règles de QSM sur les droits et le total payé. |
| Transferts, lots, séries et inventaires | Étendre les mouvements avec les lots/séries, rattacher les expéditions et réceptions au transfert, réutiliser le journal pour les ajustements justifiés et conserver l’historique des réservations. |
| Alertes, reçus et tableau de bord | Lire les ventes et mouvements confirmés. Une alerte de stock bas se déclenche au franchissement du seuil. Les rapports de marge demandent une méthode de coût validée et des coûts d’achat historisés. |
| Reprise hors ligne | Une future file locale conserverait les demandes stables jusqu’au retour du réseau. Le serveur confirmerait le stock, signalerait les conflits et garderait un seul journal de référence. |

## Recette avant extension

1. **Vente et rejeu.** Charger dix sacs de ciment, en vendre deux et constater huit sacs. Répéter la confirmation avec la même clé, vérifier le même ticket, le même stock et un seul enregistrement effectif du paiement et de la sortie.
2. **Concurrence et interruption.** Essayer de vendre le dernier article depuis deux sessions. Une seule vente aboutit. Couper la réponse après validation et vérifier que le prochain essai récupère le résultat sans double comptage.
3. **Unités.** Scanner un carton de vingt pièces et constater une sortie de vingt dans l’unité de stock. Confirmer le maintien de la quantité lors d’un rejeu technique. Contrôler le comptage si deux cartons sont scannés volontairement.
4. **Paiement et capture.** Essayer une confirmation de paiement dupliquée, tardive ou associée à un montant différent. Mesurer ensuite, par famille d’articles, les articles oubliés, les lectures en trop et les validations manuelles nécessaires pour chaque équipement.
5. **Passage à la caisse autonome.** Tester les cas de produit inconnu, d’article retiré du panier et de passage avec deux paniers voisins. Choisir les produits et situations éligibles à partir des résultats mesurés en magasin.
