# QSM — Pilote de vente connectée

Le pilote associe le scan, l’encaissement en espèces et la consultation du stock dans QSM Flutter à un serveur FastAPI et à une base PostgreSQL dédiée. La confirmation enregistre la vente, le paiement, la sortie de stock et l’audit ensemble. Le terminal conserve la référence des ventes et des réceptions jusqu’à la confirmation, y compris après redémarrage.

## Lancer le serveur sur le PC

Dans le dossier `backend`, avec Python 3.11 ou plus récent et Docker démarré, installe les dépendances et démarre la base. Choisis le mot de passe de cette base de test et réutilise-le aux lancements suivants.

```powershell
py -3.11 -m venv .venv
.\.venv\Scripts\python.exe -m pip install -e ".[test]"
$env:POSTGRES_PASSWORD = Read-Host "Mot de passe de la base de test" -MaskInput
$qsmEncodedPassword = [uri]::EscapeDataString($env:POSTGRES_PASSWORD)
$env:DATABASE_URL = "postgresql+psycopg://qsm:$qsmEncodedPassword@127.0.0.1:55432/qsm"
docker compose up -d --wait db
.\.venv\Scripts\python.exe -m alembic upgrade head
.\.venv\Scripts\python.exe -m app.seed proprietaire
.\.venv\Scripts\python.exe -m uvicorn app.main:app --host 127.0.0.1 --port 8000
```

La commande `app.seed` crée le magasin, son emplacement et sa première caisse. Elle demande un mot de passe de compte QSM. Pour un autre compte, ajoute `--role CASHIER` ou `--role STOCK_KEEPER`. La documentation interactive de l’API est disponible à [127.0.0.1:8000/docs](http://127.0.0.1:8000/docs).

Les connexions sont limitées par adresse cliente et par mode sur une fenêtre d’une minute. La limite est partagée entre les instances via PostgreSQL. Un dépassement renvoie HTTP 429 avec `Retry-After`. Derrière un proxy, configure les adresses de proxy de confiance d’Uvicorn avec `--forwarded-allow-ips` et limite l’accès direct au serveur. Utilise HTTPS pour les connexions hors du poste local.

Le propriétaire connecté peut fermer les autres sessions avec `POST /api/v1/auth/logout-others`. Sa session courante reste active. Une déconnexion normale ferme uniquement le jeton fourni.

## Signature Android de distribution

Pour une compilation release, configure les variables d’environnement `QSM_KEYSTORE_PATH`, `QSM_KEYSTORE_PASSWORD`, `QSM_KEY_ALIAS` et `QSM_KEY_PASSWORD`. Le chemin doit désigner le magasin de clés de distribution. Conserve les secrets dans le gestionnaire de secrets de la chaîne de livraison. Les tâches release échouent si la signature est absente.

## Préparer le test des dix sacs

1. Connecte-toi via `POST /api/v1/auth/login` et renseigne le jeton dans **Authorize**.
2. Crée le produit via `POST /api/v1/products` avec `sku` `CIM-50`, `name` `Sac de ciment`, `stock_unit` `sac`, `retail_minor` `550000` et `codes` `[{"code":"CIM50","unit":"sac"}]`. Les entiers monétaires sont exprimés en centièmes internes à QSM.
3. Récupère l’emplacement avec `GET /api/v1/cash-registers`. Charge dix unités via `POST /api/v1/stock/adjustments` avec `kind` `OPENING`, `quantity` `10`, l’identifiant du produit, celui de l’emplacement et un motif. Renseigne une clé UUID dans `Idempotency-Key`.
4. Dans QSM Pilote, connecte-toi, ouvre une caisse et ajoute deux fois le code `CIM50`. Encaisse et vérifie le ticket de **11 000 FCFA**. Ouvre **Stocks**, cherche `CIM50` et actualise le solde.

## Tester le stock avec deux comptes

1. Crée un compte **magasinier** avec `app.seed magasinier --role STOCK_KEEPER` et un compte **caissier** avec `app.seed caissier --role CASHIER`. Les deux se connectent à la même adresse du serveur.
2. Dans **Stocks**, le magasinier cherche le produit et appuie sur **Réceptionner** à côté de la référence. Il choisit la ligne du bon emplacement, indique **20** sacs et renseigne le motif ou la référence du bon. La réception directe trace l’entrée et son auteur.
3. Le caissier ajoute deux sacs au panier et valide l’encaissement. Avec **10** sacs au départ et une réception de **20**, chaque compte doit lire **28** sacs en actualisant **Stocks**.
4. Si la réponse de la réception se perd, le magasinier utilise **Vérifier la réception en attente** dans **Stocks**. QSM rejoue la même demande et le serveur renvoie le résultat correspondant.

Sur un seul appareil, déconnecte le magasinier avant de te connecter comme caissier, puis reconnecte le magasinier pour vérifier le solde. Sur deux appareils, garde un compte ouvert sur chacun et actualise **Stocks** après chaque opération.

Applique `alembic upgrade head` avant de démarrer le serveur avec l’écran Stocks. La réception directe sert aux tests du mouvement entrant. Le rapprochement des commandes et la gestion des livraisons partielles feront partie du module Achats connecté.

Pour relancer les tests automatisés, fournis l’adresse d’une base PostgreSQL de test. Les tests exécutent les migrations dans leurs propres schémas.

```powershell
$env:QSM_TEST_DATABASE_URL = $env:DATABASE_URL
.\.venv\Scripts\python.exe -m pytest -q
```

## Ouvrir le pilote sur Android

Le serveur de test doit tourner sur le PC. Branche le téléphone en USB avec le débogage activé. Depuis `QSM_Prototype`, transfère le port et lance l’application de test sous le nom **QSM Pilote**.

```powershell
$qsmAdb = Join-Path $env:LOCALAPPDATA 'Android/Sdk/platform-tools/adb.exe'
& $qsmAdb devices
$qsmAndroid = Read-Host 'Identifiant de l’appareil dans la liste'
& $qsmAdb -s $qsmAndroid reverse tcp:8000 tcp:8000
flutter run -d $qsmAndroid --debug --dart-define=QSM_API_URL=http://127.0.0.1:8000
```

Le pilote utilise les comptes du serveur. Pour reprendre une vente ou une réception en attente, reconnecte-toi avec le compte et l’adresse du serveur utilisés lors de l’opération. Utilise une adresse HTTPS pour un serveur accessible sur Internet. Le mode de démarrage habituel de QSM s’utilise sans l’option `QSM_API_URL`.

## Relier deux téléphones par un point d’accès Wi-Fi

1. Utilise le point d’accès mobile du PC et connecte les deux téléphones à son Wi-Fi. Si le point d’accès est fourni par un téléphone, connecte le PC et l’autre téléphone à ce réseau.
2. Sur le PC, récupère dans `ipconfig` l’IPv4 de la carte reliée au point d’accès. Initialise la base comme dans la procédure de lancement et démarre le serveur avec `--host` suivi de cette IPv4 et `--port 8000`.
3. Dans **QSM Pilote**, touche **Adresse du serveur** à l’écran de connexion. Saisis `http://ADRESSE_DU_PC:8000` avec l’IPv4 relevée, puis touche **Tester la connexion** sur chaque téléphone.
4. Connecte le magasinier sur un appareil et le caissier sur l’autre. Après une réception ou une vente, actualise **Stocks** pour consulter le solde partagé.

Pour ce test local, le PC garde FastAPI et PostgreSQL en service sur le réseau Wi-Fi. QSM 1.12 et QSM 1.6 utilisent leurs bases locales respectives. Le partage du stock passe par **QSM Pilote**.

## Associer les appareils depuis QSM

**Appareils du magasin** se trouve dans **Menu → Administration** de l’application principale. Pour la recette, applique `alembic upgrade head` à la base de test du PC afin d’installer toutes les migrations disponibles. Prépare les comptes serveur **propriétaire**, **magasinier** et **caissier** avec `app.seed` selon la procédure de lancement.

Sur le point d’accès, saisis l’adresse du PC dans l’écran **Appareils du magasin**. Le client de test accepte une IPv4 privée en HTTP. Le client de distribution utilise HTTPS.

1. Depuis **Générer un code**, connecte-toi avec le compte serveur propriétaire et indique le compte du magasinier. Crée un second code pour le compte du caissier. Chaque code reste valable 15 minutes et associe un seul appareil.
2. Sur chaque téléphone, ouvre **Associer cet appareil**. Indique son nom, l’adresse du PC, le compte serveur correspondant et le code reçu.
3. Sauvegarde la base locale. Si le stock du PC est la référence choisie, ouvre **Reprendre le stock de départ**, vérifie le magasin et la date du solde, puis confirme la reprise. Les références et codes d’emplacement compatibles sont rapprochés. En cas d’écart, QSM signale l’article ou l’emplacement à contrôler et annule la reprise.
4. Vérifie le catalogue, les codes-barres et les quantités sur chaque téléphone. Change ensuite l’adresse du PC sur le point d’accès et utilise **Vérifier ou modifier l’adresse** avec le même compte. QSM retrouve le même magasin et le même appareil.

Pour la recette, répète l’initialisation sur une base d’essai. Le stock repris conserve sa date et chaque mouvement d’ouverture apparaît une seule fois. Après restauration d’une sauvegarde, associe à nouveau l’installation. QSM retrouve le stock de départ déjà repris dans la sauvegarde.

## Synchroniser les opérations dans QSM

L’application principale QSM se relie au magasin sur le PC. Applique `alembic upgrade head` à la base PostgreSQL de **test** pour installer les migrations disponibles. QSM met sa base locale à jour au démarrage et conserve les opérations en attente.

1. Relie le PC et les deux téléphones au même point d’accès. Dans QSM, associe les appareils et reprends le stock de départ sur chacun. Si le stock a été repris avec le lot 2, ouvre d’abord **Administration → Appareils du magasin → Vérifier le stock de départ**. Le rapprochement contrôle les correspondances du catalogue et les quantités avant de rejoindre le journal actuel.
2. Dans **Stocks**, touche **Activer la reprise** sur chaque appareil et saisis le mot de passe du compte serveur associé. QSM enregistre un accès de synchronisation propre à l’appareil qui expire après 30 jours. Le mot de passe sert à l’activation. **Synchroniser** reste disponible après l’activation.
3. Sur une base d’essai, prépare `CIM-TEST` avec **10 sacs** à **5 500 FCFA**. Réceptionne **20 sacs** avec le magasinier. Avec le responsable, attribue au moins **2 sacs** à la caisse avant la vente, comme indiqué ci-dessous. Une fois le quota visible en **Caisse**, ouvre une session et vends **2 sacs** en espèces dans **Ventes**.
4. Après synchronisation, les deux téléphones doivent afficher **28 sacs** dans **Stocks**. Vérifie **11 000 FCFA** dans la session du caissier et un seul encaissement dans le journal partagé. Le test serveur renvoie chaque demande avec son identifiant d’origine pour vérifier l’unicité des effets.

Dans **Stocks** et **Caisse**, le journal indique **En attente**, **Synchronisé** ou **À valider** et la date de la dernière synchronisation complète. Les encaissements du magasin apparaissent dans **Derniers encaissements partagés**. Le rapprochement d’une session de caisse prend en compte les montants réellement enregistrés sur cet appareil.

Les ventes, les règlements et les mouvements des réceptions d’achats ou de stock utilisent les articles et emplacements associés au serveur. Une réception avec une référence non rattachée, un lot ou un numéro de série passe **À valider**. Sur une caisse associée, la validation d’une vente exige une référence rattachée et un quota disponible pour la quantité vendue.

Les consignes configurées par unité de vente sont partagées avec les ventes. Un retour de contenant est envoyé avec la vente d’origine, la quantité et le montant calculé. Le serveur refuse un retour supérieur au nombre vendu ou un montant incohérent. Le remboursement en argent et le retour au compte client sont distincts; pour une vente partiellement payée, le crédit réutilisable et la dette déduite sont transmis séparément. Les crédits disponibles peuvent réduire une vente au comptant ou une vente à crédit, puis le solde restant est vérifié par l’hôte. Un reçu PDF de retour est accessible depuis l’historique de la vente.

## Reprendre après une coupure

Pour refaire la recette sur Android, construis le paquet **QSM Essai** avec `flutter build apk --debug --target-platform android-arm64 --dart-define=QSM_TEST_INSTALL=true`. Cette application utilise un espace de stockage dédié. Prépare un magasin d’essai sur le PC avant d’associer les téléphones.

1. Sur le téléphone du caissier, active la reprise dans **Stocks** ou **Caisse** pendant que le PC est joignable. Cette première synchronisation signale la caisse au serveur. Avec le compte local propriétaire ou responsable, ouvre **Menu → Administration → Synchronisation du magasin**. Connecte-toi avec le compte propriétaire du serveur et sélectionne **Attribuer du stock**.
2. Choisis la caisse, l’article et son emplacement. Attribue **2 sacs** de `CIM-TEST` et vérifie que **Caisse → Quantités vendables par caisse** affiche bien le quota sur le téléphone du caissier. Une attribution reste réservée à la caisse et à l’appareil d’origine jusqu’à sa consommation.
3. Coupe le point d’accès et garde les données mobiles désactivées. Réceptionne **20 sacs** sur le téléphone du magasinier et vends **2 sacs** en espèces sur celui du caissier. Les opérations apparaissent **En attente**. Redémarre le téléphone du caissier, rouvre QSM et reconnecte-toi à ton compte local.
4. Rétablis le point d’accès et laisse QSM ouvert sur chaque téléphone. L’application vérifie la liaison au PC à l’ouverture de la session, au retour au premier plan et toutes les 15 secondes pendant l’utilisation. Attends l’état **Synchronisé**, puis vérifie **28 sacs** sur les deux appareils, **11 000 FCFA** dans la caisse locale et un seul encaissement dans le journal partagé.
5. Pour la recette du dernier sac, utilise un autre article d’essai avec **1 unité** au départ et deux appareils associés comme caissiers. Attribue l’unité à une seule caisse et synchronise-les avant la coupure. Une fois déconnectées, la caisse qui a reçu le quota peut vendre l’unité. La vente est refusée sur l’autre caisse avant l’écriture de l’encaissement.

Dans **Administration → Synchronisation du magasin**, ouvre un conflit pour lire la référence, les quantités, l’auteur, le motif et les encaissements associés. Après contrôle, **Décider** permet de consigner le rapprochement et sa justification. Sur les opérations compatibles, **Relancer le même envoi** réutilise l’identifiant d’origine et conserve les mouvements et paiements locaux déjà enregistrés.

Une restauration chiffrée crée une nouvelle identité d’appareil. Associe de nouveau l’installation et rapproche les opérations de l’ancien appareil avec le responsable avant une nouvelle attribution.
