# Feuille de route QSM

## Résultat à atteindre

Faire fonctionner une seule application QSM pour un magasin et une petite équipe. Sur un téléphone, le catalogue, les achats, les stocks, les ventes et la caisse utilisent la même base locale. Avec deux téléphones, le magasinier et le caissier échangent leurs opérations via un point d’accès Wi-Fi local, même sans Internet. Pendant une coupure du réseau, chaque appareil conserve ses opérations et les transmet à la reconnexion.

Le PC héberge le stock partagé pour les premiers essais. Le mode **Téléphone hôte** vient après la validation du partage et de la reprise après coupure.

## Où en est le projet

- **QSM 1.12 sur un appareil** — Les tests locaux ont validé la mise à jour du stock par une réception d’achat, la vente avec encaissement, les réservations et le suivi des livraisons. La prise en main complète sur le Samsung reste à valider. [Test Achats et Stocks](../test/modules_sqlite_test.dart) · [Tests de vente et de caisse](../test/operations_16_test.dart)
- **QSM Pilote avec le PC** — Le Samsung a lu le stock de démonstration sur le Wi-Fi local. Le serveur sait reconnaître une demande renvoyée et protéger le dernier article quand deux caisses sont connectées. [Tests du serveur](../../backend/tests/test_sales.py) · [Configuration du point d’accès](../../backend/README.md#relier-deux-téléphones-par-un-point-daccès-wi-fi)
- **Stock partagé dans QSM** — L’application principale garde les ventes, paiements et réceptions dans une file locale. Le Samsung et l’Infinix ont convergé à 28 sacs après une coupure et le redémarrage du Samsung. Le test du dernier sac a accordé la vente à une seule caisse. Un nouvel essai a validé la reprise sur le Samsung relié au PC par Wi-Fi avec son accès Internet coupé. La reprise des deux téléphones avec la connexion Internet du point d’accès coupée reste à vérifier. [Procédure de reprise](../../backend/README.md#reprendre-après-une-coupure)

## Lots à suivre

### 1. Valider l’usage sur le Samsung

- [ ] Ouvrir **QSM**, créer le compte propriétaire si l’application le demande et vérifier l’accès à **Catalogue**, **Stocks**, **Achats**, **Ventes** et **Caisse**.
- [ ] Dans une base d’essai, créer un sac de ciment avec la référence `CIM-TEST` et un prix de vente de **5 500 FCFA**. Saisir un stock initial de **10 sacs** au magasin principal.
- [ ] Avec le Wi-Fi et les données mobiles coupés, faire la réception d’essai dans **Achats**, ouvrir la caisse et vendre deux sacs. Réussir la recette ci-dessous sur un appareil et vérifier le même solde après réouverture de QSM.
- [ ] Créer une sauvegarde chiffrée et vérifier sa restauration sur une installation d’essai. Garder une fiche courte pour refaire le parcours. [Procédure de sauvegarde](../README.md#documents-et-sauvegardes)

### 2. Associer les téléphones dans QSM

- [ ] Ajouter **Appareils du magasin** dans l’application principale. Prévoir une adresse de serveur saisissable, un code d’association et un état visible de la connexion.
- [ ] Donner au magasin et à chaque téléphone un identifiant stable. L’association et la reprise des opérations doivent fonctionner quand le PC change d’adresse sur le point d’accès.
- [ ] Choisir la base de référence après sauvegarde. Au premier raccordement, reprendre le catalogue, les codes-barres, les unités, les emplacements et les quantités validées. Vérifier les correspondances par référence et emplacement. Dater le stock de départ et conserver l’historique dans la sauvegarde de la base d’origine.
- [ ] Créer ou associer les comptes du magasinier et du caissier. Valider le lot en raccordant deux téléphones au même magasin et en relançant l’initialisation sur un appareil d’essai. Chaque produit et chaque stock initial doivent apparaître une seule fois.

### 3. Partager les premières opérations via le PC

- [ ] Enregistrer les ventes, les paiements et les réceptions dans la base locale de QSM. Enregistrer ensemble chaque opération, ses effets sur le stock et la caisse, et sa mise en attente d’envoi, dans une même transaction.
- [ ] Donner un identifiant unique à chaque opération. Le serveur accuse réception, renvoie le même résultat à chaque renvoi et fournit les mises à jour depuis la dernière synchronisation.
- [ ] Actualiser **Stocks** et **Caisse** à réception des mises à jour. Afficher **En attente**, **Synchronisé** ou **À valider** avec la date de dernière synchronisation.
- [ ] Réussir la recette sur deux téléphones reliés au point d’accès, avec le PC comme hôte et Internet indisponible. Renvoi de la même vente et de la même réception inclus.

### 4. Reprendre après coupure et traiter les conflits

- [ ] Restaurer la file d’opérations après fermeture ou redémarrage de l’application et reprendre l’envoi à la reconnexion.
- [ ] Attribuer à chaque caisse une quantité vendable hors réseau, par produit et emplacement. Avec un seul sac disponible, attribuer le droit de le vendre à une seule caisse. Tester le cas avec les deux téléphones déconnectés.
- [ ] Faire remonter les opérations à examiner au responsable avec la référence, la quantité, l’auteur et le motif. Conserver les mouvements, les paiements et les décisions dans le journal.
- [ ] Réussir la recette en coupant le point d’accès avant la réception et la vente. Redémarrer le téléphone du caissier avant de rétablir le réseau. Vérifier le solde sur les deux appareils et l’unicité de chaque mouvement et de chaque encaissement.

### 5. Mettre le pilote en service dans le magasin

- [ ] Faire réaliser la recette complète par le magasinier et le caissier eux-mêmes. Vérifier la première connexion, une lecture de code-barres, la réception, la vente et la clôture de caisse. [Guide et feuille de recette](guide_pilote_qsm.md)
- [x] Documenter la reconnexion d’un téléphone, les opérations en attente et la restauration. Restaurer l’archive d’essai du Samsung sur une base QSM isolée. [Procédure de sauvegarde et de restauration](guide_pilote_qsm.md#sauvegarder-et-restaurer)
- [ ] Étendre le partage module par module après ce premier usage. Commencer par les commandes d’achat et les réceptions partielles, puis les clients et crédits, les livraisons, les inventaires et les transferts. Pour chaque module ajouté, vérifier son effet sur **Stocks** et **Caisse**.

Le code du téléphone hôte partage les commandes d’achat, leurs bons et le reliquat après réception partielle. Il partage aussi les fiches clients, les créances et les règlements de crédits, avec contrôle du plafond sur l’hôte. La validation sur les appareils reste à faire. [Achats partagés](telephone_hote_qsm.md#partager-une-commande-et-ses-réceptions) · [Clients et crédits partagés](telephone_hote_qsm.md#partager-les-clients-et-régler-un-crédit)

### 6. Utiliser un téléphone comme hôte si le magasin travaille sans PC

- [x] Intégrer dans le code **Téléphone hôte**, le service local et le stock commun. Réutiliser le parcours de synchronisation des appareils et ajouter les QR Wi-Fi et d’association.
- [x] Intégrer au catalogue l’aperçu Code 128 et l’export des étiquettes en PDF. [Parcours du téléphone hôte et des étiquettes](telephone_hote_qsm.md)
- [x] Tester les deux téléphones avec un point d’accès local et Internet indisponible. Arrêter puis redémarrer l’hôte, reconnecter l’autre téléphone et rejouer la recette en vérifiant le journal et les soldes. Validé le 14 décembre 2026 sur Samsung SM A145P (hôte) et Infinix X680B (invité) : réception de 20 sacs, attribution de 2 sacs à la caisse, vente de 2 sacs à 11 000 FCFA pendant la coupure Wi-Fi, redémarrage de l’hôte avec nouveau réseau Wi-Fi et resynchronisation automatique.

## Recette commune des dix sacs

| Action | Résultat attendu |
| --- | --- |
| Préparer `CIM-TEST` au magasin principal | **10 sacs** à **5 500 FCFA** l’unité |
| Réceptionner 20 sacs avec le compte habilité | **30 sacs** sur le téléphone du magasinier |
| Vendre 2 sacs et encaisser en espèces | Sortie de **2 sacs** et **11 000 FCFA** enregistrés en caisse |
| Relancer QSM après le parcours sur un seul téléphone | Le solde de **28 sacs** et le ticket sont toujours consultables |
| En mode partagé, actualiser sur les deux téléphones | Les deux affichent **28 sacs** après synchronisation |
| Renvoyer les demandes d’essai avec leurs identifiants d’origine | Une réception, une vente et un encaissement dans le journal |

Au lot 4, réserver au caissier au moins **2 sacs** sur le stock de départ avant de couper le point d’accès. Il pourra alors vendre pendant la coupure tandis que le magasinier enregistre la réception sur son appareil.

## Suivi

À la fin de chaque séance, noter le dernier test réussi, l’appareil utilisé et le premier point à reprendre. Cocher un lot quand sa recette réussit sur l’équipement prévu.

| Date | Lot testé | Appareils | Résultat et prochain point |
| --- | --- | --- | --- |
| 11 décembre 2026 | 1 | Émulateur Android | Réception, vente et caisse vérifiées hors réseau avec le paquet QSM 1.12 existant. Après réouverture et restauration de la sauvegarde chiffrée, 28 sacs et 11 000 FCFA en caisse. [Fiche de recette](recette_lot1_qsm.md) |
| 11 décembre 2026 | 2 | PC, schémas PostgreSQL de test | Écran d’association et reprise du stock de départ intégrés au code. Les tests serveur valident les deux comptes et leur stock de départ commun. La recette Android sur deux téléphones reste à faire. [Procédure d’association](../../backend/README.md#associer-les-appareils-depuis-qsm) |
| 11 décembre 2026 | 3 | PC, PostgreSQL de test et SQLite en mémoire | Le serveur confirme 28 sacs et un seul encaissement de 11 000 FCFA après renvoi de la réception et de la vente. Migration SQLite 23 et contraintes vérifiées en mémoire. Code Dart analysé. La recette Android reste à faire sur deux téléphones reliés au point d’accès avec Internet coupé. [Procédure](../../backend/README.md#synchroniser-les-opérations-dans-qsm) |
| 11 décembre 2026 | 4 | PC, PostgreSQL de test et SQLite | Reprise de la file intégrée au code, attribution du dernier sac à une seule caisse et décisions enregistrées dans le journal. Vérifier la coupure du point d’accès, le redémarrage du caissier et la reprise automatique sur deux téléphones physiques. [Procédure](../../backend/README.md#reprendre-après-une-coupure) |
| 11 décembre 2026 | 4 | Samsung Galaxy A14, Infinix X680B et PC | QSM Essai avec un magasin dédié. Hors réseau, 30 sacs sur l’Infinix et 8 sur le Samsung. Après redémarrage du Samsung, vente en attente et 11 000 FCFA en caisse conservés. Après reconnexion au Wi-Fi, 28 sacs sur les deux téléphones et sur le PC. Les renvois de la réception et de la vente ont conservé les mêmes accusés de réception, les mêmes soldes et un seul encaissement pour cette vente. Le dernier sac d’une autre référence a été vendu sur le Samsung et refusé sur l’Infinix faute de quota. Le point d’accès 4G conservait sa passerelle Internet après reconnexion. |
| 11 décembre 2026 | 5 | Samsung Galaxy A14, Infinix X680B et PC | Première connexion avec les rôles Caissier et Magasinier. Lecture caméra de `999400000001` confirmée sur l’Infinix avec le résultat `CIM-TEST`. Un sac reçu sur deux dans `ACH-L5-001`, puis un sac vendu et un seul encaissement de 5 500 FCFA dans `VTE-L5-001`. Stock partagé revenu à 28 sacs et clôture à 0 FCFA d’écart. L’archive chiffrée du Samsung, créée avant cette réception, a restauré 28 sacs, deux encaissements totalisant 16 500 FCFA et leur session clôturée sans écart sur une base isolée du PC. La nouvelle identité est apparue sans association active. La restauration depuis l’interface Android et la prise en main complète par l’équipe restent à valider. [Guide du pilote](guide_pilote_qsm.md) |
| 11 décembre 2026 | 3 et 4 | Samsung Galaxy A14, Infinix X680B et PC | Dans QSM Essai, la vente `VTE-LAN-01` et la réception `BR-LAN-01` ont été validées avec le Wi-Fi et les données mobiles coupés sur les deux téléphones. Le Samsung affichait 27 sacs et une opération en attente. À la reconnexion, les deux appareils et le PC ont retrouvé 28 sacs. Le Samsung a atteint l’état Synchronisé avec le serveur local joignable et Internet inaccessible. Les requêtes renvoyées avec leurs identifiants d’origine ont reçu les mêmes accusés, avec une seule entrée, une seule sortie et un seul encaissement de 5 500 FCFA pour cet essai. Le PC et l’Infinix avaient accès à Internet lors de la reconnexion. Les réglages réseau d’origine ont été rétablis. |
| À renseigner | 1 | Samsung | Créer l’article et vérifier le premier parcours hors ligne |
