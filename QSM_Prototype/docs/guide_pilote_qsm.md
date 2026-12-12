# Guide du pilote QSM en magasin

Le magasinier réceptionne sur l’Infinix et le caissier encaisse sur le Samsung. Le PC héberge le stock partagé. Pour la prise en main, ouvre **QSM Essai** sur les deux téléphones et travaille dans le magasin d’essai.

## Avant de commencer

1. Relie le PC et les deux téléphones au même point d’accès. Laisse le serveur d’essai démarré sur le PC. Le propriétaire vérifie le nom du magasin dans **Administration → Appareils du magasin**. Dans **Stocks**, vérifie le solde de départ et l’heure de la dernière synchronisation. [Association des appareils](../../backend/README.md#associer-les-appareils-depuis-qsm)
2. Sur chaque téléphone, le propriétaire ouvre **Menu → Administration → Nouveau compte**. Il choisit **Magasinier** ou **Caissier**, puis transmet les identifiants à la personne concernée. L’employé se connecte avec son compte local. Le compte serveur associé à l’appareil sert à la synchronisation.
3. Utilise le **Magasin principal** pour chaque opération de la recette. Note le stock de départ de l’article **CIM-TEST** et vérifie son prix de **5 500 FCFA**. Avant la vente, le responsable vérifie que la caisse peut vendre au moins un sac. [Attribution de stock à la caisse](../../backend/README.md#reprendre-après-une-coupure)

## Magasinier

1. Dans le **Catalogue**, touche l’icône de lecture à droite du champ de recherche. Autorise l’accès à la caméra si Android le demande. Présente le code de démonstration devant l’objectif. La recherche doit afficher **CIM-TEST**, le ciment 50 kg. [Code-barres d’essai à afficher ou imprimer](code_barres_cim_test.png)
2. Dans **Achats → Commandes**, ouvre la commande du fournisseur. Pour préparer l’exercice, utilise **Nouvelle commande** pour commander **2 sacs** au **Magasin principal**. Si la liste des fournisseurs est vide, ajoute un fournisseur d’essai dans l’onglet **Fournisseurs**.
3. Touche **Réceptionner**. Saisis la référence du bon, choisis **Magasin principal** et indique **1 sac reçu**. Après validation, la commande doit afficher **Réception partielle** et **1 sur 2 sacs reçus**.
4. Dans **Stocks**, vérifie l’entrée d’un sac. Après synchronisation, le même stock doit apparaître sur le Samsung. Sur cette version, le mouvement de stock est partagé. Consulte la commande et son bon de réception dans **Achats** sur le téléphone qui a enregistré la réception.

## Caissier

1. Dans **Caisse**, ouvre une session sur **Caisse principale** et saisis le fond de caisse présent. Pour l’exercice, prends **0 FCFA** comme fond et assure-toi que la session utilisée est celle de l’essai.
2. Dans **Ventes → Nouvelle vente**, saisis une référence, sélectionne **Magasin principal**, puis ajoute **1 sac** de **CIM-TEST**. Le formulaire propose aussi le lecteur de codes-barres. Enregistre, ouvre la vente et touche **Valider la vente**. Vérifie le total de **5 500 FCFA** et le règlement en espèces avant de toucher **Valider et enregistrer**. Consulte ensuite le ticket et l’encaissement.
3. Une fois les deux appareils synchronisés, contrôle que le solde de **CIM-TEST** est revenu au stock de départ de cet exercice. La réception d’un sac et la vente d’un sac se compensent.
4. Depuis **Caisse → Caisse principale → Clôturer**, compte les espèces de cette session et saisis le montant. Avec un fond de **0 FCFA** et une seule vente d’essai en espèces, le théorique est de **5 500 FCFA**. Vérifie l’écart et transmets toute différence au responsable.

## Reconnecter un téléphone

1. Rejoins le point d’accès utilisé par le PC et ouvre **Stocks** ou **Caisse**. Lis la date affichée sous **Journal du magasin**. Si l’adresse du PC a changé, le propriétaire ouvre **Menu → Administration → Appareils du magasin → Vérifier ou modifier l’adresse**. Il saisit l’adresse actuelle du PC et utilise le même compte serveur, puis touche **Vérifier et enregistrer**. [Connexion au point d’accès](../../backend/README.md#relier-deux-téléphones-par-un-point-daccès-wi-fi)
2. **En attente** indique une première synchronisation à effectuer ou des opérations à transmettre. Garde la référence de chaque écriture et touche **Synchroniser** lorsque le PC est joignable. Si le bouton affiche **Activer la reprise**, utilise le mot de passe du compte serveur associé.
3. **Synchronisé** indique que QSM ne signale aucune opération en attente. Pour confirmer que les informations sont à jour, vérifie l’heure affichée et compare les quantités sur les deux téléphones.
4. **À valider** demande un contrôle. Ouvre **Voir les détails**, relève la référence de l’opération et transmets-la au responsable. Il ouvre **Menu → Administration → Synchronisation du magasin** pour examiner le motif et consigner sa décision. S’il faut renvoyer l’opération, il utilise **Relancer le même envoi** lorsque cette action est disponible. [Traitement des opérations en attente](../../backend/README.md#reprendre-après-une-coupure)

## Sauvegarder et restaurer

1. Avec le compte propriétaire, ouvre **Menu → Administration → Sauvegardes locales → Créer une sauvegarde**. Choisis une phrase secrète d’au moins **12 caractères**, puis utilise **Choisir le fichier** pour enregistrer l’archive `.qsmbackup`. Conserve une copie du fichier hors du téléphone et sa phrase secrète à part.
2. Sur une installation d’essai, ouvre **Sauvegardes locales → Restaurer une sauvegarde**. Sélectionne le fichier, saisis sa phrase secrète et touche **Vérifier et restaurer**. La base et les comptes locaux de l’installation sont remplacés par ceux de l’archive. QSM conserve une copie chiffrée de l’état précédent, accessible par **Exporter l’état précédent**.
3. Reconnecte-toi avec un compte présent dans la sauvegarde. Vérifie que le stock, la vente, l’encaissement et la clôture correspondent aux relevés pris à la date de l’export.
4. L’installation restaurée dispose d’une nouvelle identité. Dans **Appareils du magasin**, vérifie que QSM propose **Associer cet appareil**. Le responsable rapproche les écritures et les quantités réservées à l’ancien appareil avec le PC avant toute nouvelle association ou attribution. Le journal partagé sur le PC utilise sa propre base PostgreSQL. [Reprise après restauration](../../backend/README.md#reprendre-après-une-coupure)

## Feuille de recette à remplir par l’équipe

| Personne | Contrôle | À relever |
| --- | --- | --- |
| Magasinier | Première connexion et lecture caméra | Référence affichée après le scan |
| Magasinier | Réception partielle | Référence du bon, quantité reçue, stock obtenu |
| Caissier | Vente et clôture | Référence, montant du ticket, espèces théoriques et comptées, écart |
| Responsable | Reconnexion au point d’accès avec Internet coupé | Heure de synchronisation, stock lu sur chaque appareil et résultat |
| Propriétaire | Sauvegarde et restauration d’essai | Date de l’archive, stock, encaissements, état de la caisse |

Utilise les résultats de cette séance pour décider avec l’équipe du passage au stock réel. [Feuille de route](feuille_de_route_qsm.md)
