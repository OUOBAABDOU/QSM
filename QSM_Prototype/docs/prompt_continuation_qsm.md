# Reprendre le développement de QSM 1.12

Tu reprends **QSM — Quincaillerie Stock Manager**, application Flutter/Dart en français pour Android et Windows, avec SQLite en local et des montants en FCFA. Le projet se trouve dans `QSM_Prototype/`. Le point de départ audité est QSM **1.12.0+22**, schéma SQLite **21**, commit `694862a`. La suite de référence a passé **46 tests**. Relis l’état du code du dépôt courant avant d’appliquer ces constats.

Travaille dans Flutter et SQLite avec les composants QSM existants. Pour cette intervention, garde le LAN, le Cloud, le backend, la synchronisation et le matériel avancé dans les lots ultérieurs. Les vérifications de ce lot se font avec les tests Flutter et l’analyse statique. La compilation de l’APK est reportée.

## Premier chantier — Attribuer les opérations manuelles de caisse

Livrer le correctif complet de l’écran Caisse jusqu’à la base. Les appels actuels de `cash_screen.dart` à `openSession`, `recordPayment`, `recordCashMovement` et `closeSession` omettent l’utilisateur connecté. Le dépôt peut donc enregistrer `opened_by`, `created_by` ou `closed_by` à `NULL`. Le POS transmet déjà son utilisateur pour les paiements liés à la vente.

1. Vérifie le parcours courant dans `lib/screens/cash_screen.dart`, `lib/data/cash_repository.dart`, `lib/data/pos_repository.dart`, `lib/data/security_repository.dart`, `lib/data/operation_transaction.dart` et `lib/widgets/session_scope.dart`. Utilise les tests existants de `test/operations_08_test.dart` et `test/operations_16_test.dart` comme référence.
2. Pour l’ouverture, l’encaissement manuel libre ou lié à une vente, les entrées/sorties d’espèces et la clôture, associe l’utilisateur de la session active. Vérifie `cash.manage` au moment de l’écriture dans la transaction métier et inscris un événement d’audit avec l’auteur, le type et la référence de l’opération. L’écriture de caisse et sa trace doivent réussir ou être annulées ensemble. Prends en charge les anciennes lignes à auteur vide.
3. Réutilise les mécanismes de session, d’audit et de transaction existants. Vérifie la compatibilité du POS, des reçus PDF, du calcul du solde théorique et de la clôture. Les données et droits déjà en base doivent être lisibles après évolution. Si une migration est nécessaire, fais-la de manière additive et teste-la sur une copie.
4. Ajoute une régression ciblée qui passe par l’entrée réellement utilisée par l’écran Caisse. Vérifie les champs d’auteur et la présence des traces avec le bon identifiant utilisateur. Teste aussi un formulaire ouvert dont le droit est révoqué avant la validation, un échec de journalisation et la répétition d’une clôture.

## Critères de recette de ce chantier

- Chaque ouverture, mouvement et clôture est imputé à son opérateur réel. Fais ouvrir la caisse par un utilisateur et enregistrer une opération par un second utilisateur autorisé pour vérifier cette distinction. Le journal d’audit permet de retrouver les événements par référence.
- Avec **10 000 FCFA** de fond, **2 500 FCFA** encaissés en espèces, **1 000 FCFA** par carte, une entrée d’espèces de **400 FCFA** et une sortie de **300 FCFA**, le solde théorique d’espèces est **12 600 FCFA**. Si le caissier compte **12 500 FCFA**, l’écart affiché est **−100 FCFA**.
- Un droit révoqué ou une erreur d’écriture du journal laisse la caisse dans l’état précédant la tentative. Une seconde tentative de clôture conserve un seul événement de clôture. Les parcours POS existants continuent à enregistrer paiements, stock et reçus correctement.

Depuis `QSM_Prototype`, exécute les tests ciblés puis `flutter test --no-pub --reporter expanded` et `flutter analyze --no-pub`. Indique les commandes et résultats obtenus, toute différence par rapport à la référence, les fichiers modifiés et ce qui reste à valider sur appareils. Donne une courte procédure de recette pour refaire le parcours Caisse sur une base d’essai.

L’ordre des chantiers suivants est la fiabilisation du journal de stock et des validations vente/achat/transfert/retour, puis les rapports et l’ergonomie. L’[analyse du cahier des charges](analyse_evolution_qsm_1.12.md) détaille les écarts et les critères de recette des lots suivants.
