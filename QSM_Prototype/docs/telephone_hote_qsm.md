# Utiliser QSM entre téléphones

Le téléphone hôte Android crée le point d’accès Wi-Fi local de la quincaillerie et conserve son stock de référence. Le téléphone invité rejoint ce point d’accès et échange le catalogue, les commandes d’achat, les bons de réception et les mouvements de stock. Les caissiers autorisés partagent aussi les fiches clients, les créances et leurs règlements.

## Préparer le téléphone hôte

1. Sur le Samsung, ouvre la base QSM locale qui doit servir au magasin. Vérifie les articles, les emplacements, le stock et les comptes. Sauvegarde cette base depuis **Administration → Sauvegardes locales**. Pour démarrer avec des données venant d’un autre magasin, prépare une base locale et rapproche le catalogue et le stock avant de lancer le partage.
2. Crée un compte **Magasinier** ou **Caissier** pour chaque autre appareil dans **Administration → Nouveau compte**.
3. Ouvre **Administration → Téléphone hôte → Démarrer le partage**. Donne un nom au magasin et accepte l’autorisation Android demandée. Coupe les données mobiles pour la recette. Laisse QSM héberger le point d’accès pendant le travail.

## Raccorder l’Infinix

1. Sur l’hôte, touche **Afficher le QR Wi-Fi**. Sur l’Infinix, utilise le lecteur QR des réglages Wi-Fi Android ou sélectionne le réseau affiché sur le Samsung et saisis son mot de passe. Android peut demander de rester connecté à ce réseau local.
2. Sur l’hôte, touche **Inviter un appareil** et sélectionne le compte métier créé pour l’Infinix. Dans QSM sur l’Infinix, ouvre **Administration → Appareils du magasin → Scanner une invitation**. Scanne le deuxième QR, nomme l’appareil et saisis le mot de passe du compte invité. Le code d’invitation est valable 15 minutes pour un appareil. QSM vérifie l’identité du téléphone hôte indiquée par le QR.
3. Vérifie le nom du magasin et les quantités, puis confirme la reprise du stock. L’initialisation conserve les écritures existantes et signale les écarts à résoudre. Pour le travail quotidien, crée aussi le compte local **Magasinier** ou **Caissier** dans **Administration → Nouveau compte** sur l’Infinix, puis ouvre QSM avec ce compte.
4. Dans **Administration → Synchronisation du magasin** sur l’hôte, connecte le compte propriétaire et utilise **Attribuer du stock** pour donner aux caisses les quantités qu’elles pourront vendre, y compris pendant leur coupure du Wi-Fi. Chaque caisse publie son emplacement lors de sa première synchronisation.

## Préparer une étiquette

Dans **Catalogue**, touche le nom d’un produit ou l’icône **Étiquette Code 128** dans la colonne **Actions**. QSM reprend le code produit existant. Lorsqu’un article n’en a pas, le compte habilité lui attribue un identifiant interne conservé dans sa fiche. **Exporter l’étiquette en PDF** enregistre le nom, la référence et le code-barres à imprimer. Les produits du magasin partagé se gèrent sur le téléphone hôte.

## Partager une commande et ses réceptions

1. Sur l’appareil associé au compte **Magasinier**, active la **Reprise automatique** dans **Stocks**. Ouvre **Achats → Commandes** après la reprise du stock de départ. Les commandes de l’hôte sont récupérées si leurs articles et emplacements appartiennent au catalogue partagé.
2. Crée une commande avec un fournisseur, un article et la quantité commandée. La nouvelle commande saisie sur un téléphone invité apparaît **En attente d’envoi** jusqu’à la synchronisation par le point d’accès. Si le fournisseur est déjà connu sur l’hôte, utilise son code et son nom.
3. Ouvre la commande partagée, puis choisis **Réceptionner**. Chaque bon validé s’affiche dans la commande avec ses quantités. Une réception partielle met à jour le stock et le **reste à recevoir**. En cas de coupure, QSM conserve la saisie et l’hôte vérifie le reliquat à la reconnexion. Une réception excédentaire passe **À vérifier**.
4. Si une référence existe déjà dans les achats locaux du téléphone invité, QSM affiche le rapprochement à faire. Retrouve la commande de référence sur l’hôte avant de saisir son reliquat.

Le partage des achats suit les articles par quantité et par emplacement.

## Partager les clients et régler un crédit

1. Associe le deuxième téléphone à un compte **Caissier** et active la **Reprise automatique** dans **Caisse**. Dans **Contacts**, ouvre une fiche client pour lire sa créance, son plafond et ses échéances. Une fiche créée sur l’appareil invité devient disponible pour le crédit après confirmation de l’hôte.
2. Dans **Ventes**, choisis **Crédit**, sélectionne le client et saisis l’acompte éventuel à la caisse. Indique une échéance si elle a été convenue. Le téléphone hôte contrôle le plafond sur la créance du magasin. Sur le téléphone invité, attends la confirmation avant de remettre la marchandise et d’encaisser l’acompte.
3. Ouvre une session dans **Caisse**, choisis **Encaisser**, puis sélectionne la vente à régler. Saisis tout ou partie du montant restant. Après l’accord de l’hôte, l’encaissement est inscrit dans la session qui l’a saisi et le solde partagé baisse du même montant. Si deux caisses proposent des règlements qui dépassent le solde, QSM affiche la demande excédentaire **À vérifier**.
4. En cas de coupure du point d’accès, les propositions restent en attente sur l’appareil. La caisse peut clôturer sa session après l’inscription des opérations confirmées ou le refus des propositions. Le responsable peut modifier le plafond ou inscrire et régler un solde initial dans **Contacts** sur le téléphone hôte.

QSM reprend les montants encore dus sur les ventes existantes de l’hôte. Pour reprendre une ancienne créance visible seulement sur un invité, rapproche son montant et ses règlements avec la base de l’hôte.

## Vérifier le partage sur les appareils

- Démarre l’hôte avec **10 sacs** de `CIM-TEST` à **5 500 FCFA**. Vérifie que le code-barres de son étiquette retrouve le même article sur les deux téléphones.
- Attribue **2 sacs** à la caisse. Réceptionne **20 sacs** sur le poste magasinier et vends **2 sacs** à cette caisse pendant sa coupure Wi-Fi. Contrôle **En attente**, puis **Synchronisé** après reconnexion et **28 sacs** sur les deux téléphones.
- Vérifie l’unique règlement de **11 000 FCFA** dans le journal partagé. Après le redémarrage de l’hôte, relance **Démarrer le partage**. Si Android change le réseau Wi-Fi ou l’adresse, utilise les nouveaux QR pour rétablir la liaison au même magasin.

Le parcours reste à exécuter avec une version Android qui contient le code du téléphone hôte. Prépare le pilote avec des articles gérés par quantité et emplacement. La restauration d’une archive sur un nouveau téléphone demande un rapprochement avant d’y reprendre le rôle d’hôte. [Feuille de route QSM](feuille_de_route_qsm.md)
