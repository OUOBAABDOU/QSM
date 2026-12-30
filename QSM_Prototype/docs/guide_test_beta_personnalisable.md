# Guide de test — Bêta QSM personnalisable

## Fichier à installer

APK Android de test : `output/android/QSM_1.14.0_28_configuration_beta_personnalisable_debug.apk`  
Version : **1.14.0 (code 28)** · SHA-256 : `7752CD21A7B26DB30F736976793F33E458DDE1C9D05E3ECC4BE1D05181F5755A`

Il s’agit d’une compilation debug destinée aux essais. Transférer l’APK sur le téléphone Android, l’ouvrir et autoriser l’installation pour l’application de transfert si Android le demande. Les données sont stockées localement sur l’appareil. Désinstaller l’application peut les supprimer.

## Sur ordinateur Windows

La version Windows debug compilée se trouve dans `output/windows/QSM_1.14.0_28_configuration_beta_retest_debug/`. Lancer `qsm.exe` depuis ce dossier ; garder les autres fichiers et le sous-dossier `data` à côté de l’exécutable. Cette version a été ouverte sur l’ordinateur de développement.

## Premier démarrage

1. Ouvrir QSM et créer le compte propriétaire.
2. Choisir le type d’activité proposé le plus proche du commerce.
3. Dans l’écran **Configurer mon activité**, ajuster les catégories et unités proposées, ajouter celles qui manquent, puis choisir les champs personnalisés de la fiche produit et les modules à utiliser.
4. Toucher **Valider ma configuration**. Le catalogue et l’accueil s’ouvrent ensuite.
5. Ajouter quelques produits avec stock, prix et champs configurés, puis effectuer une entrée de stock et une vente d’essai.

## Parcours à faire essayer

- Le commerçant comprend-il le choix initial de son activité ?
- Peut-il renommer, ajouter ou désactiver une catégorie et une unité sans aide ?
- Les champs produit personnalisés demandés par son activité sont-ils suffisants et faciles à saisir ?
- Comprend-il les modules avancés et sait-il revenir à l’administration pour modifier la configuration ?
- Peut-il créer un article, enregistrer son stock, le retrouver et le vendre ?

Demander à chaque testeur de noter les étapes confuses, les champs manquants et les erreurs rencontrées. Utiliser des données fictives durant la bêta.

## Périmètre de cette bêta

La configuration de l’activité s’applique à l’installation locale et au catalogue produit. Elle comprend les catégories, unités, conversions disponibles dans le produit, champs personnalisés, mode avancé et modules optionnels. Le flux de configuration peut être repris depuis **Administration → Configuration de l’activité**.

Les fonctionnalités multi-appareils et synchronisation en temps réel ne font pas partie de ce parcours de validation. La version fournie n’est pas une version de production signée.
