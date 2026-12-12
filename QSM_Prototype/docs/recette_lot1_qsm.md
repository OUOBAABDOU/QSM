# Lot 1 — Premier essai de QSM hors ligne

Ce parcours utilise **QSM 1.12** avec un compte propriétaire et une base d’essai. La version déjà installée suffit pour faire le test.

## Préparer le stock

1. Ouvre l’icône **QSM** sur le Samsung. Si tu vois **Créer le compte propriétaire**, choisis tes identifiants et valide le formulaire.
2. Dans **Catalogue → Nouveau produit**, saisis `CIM-TEST` comme référence, **Ciment essai** comme désignation, l’unité **sac** et **5 500 FCFA** comme prix de vente.
3. Dans **Stocks → Nouveau mouvement → Entrée de stock**, choisis **Ciment essai** et **Magasin principal**. Entre **10 sacs** et touche **Valider**.

## Réceptionner, vendre et rouvrir

1. Coupe le Wi-Fi et les données mobiles du téléphone.
2. Dans **Menu → Achats → Fournisseurs**, crée le fournisseur d’essai `FTEST` avec le nom **Fournisseur essai**.
3. Dans **Achats → Commandes → Nouvelle commande**, crée `ACH-TEST`. Choisis **Fournisseur essai**, **Magasin principal** et **Ciment essai**. Commande **20 sacs** avec un coût unitaire d’essai de **4 000 FCFA**.
4. Ouvre la commande et touche **Réceptionner**. Saisis la référence `BR-TEST`, le lieu **Magasin principal** et la quantité reçue de **20 sacs**. Après enregistrement, **Stocks** doit montrer **30 sacs** au magasin.
5. Ouvre **Menu → Caisse → Ouvrir une session**. Sélectionne **Caisse principale** et laisse le fond initial à **0 FCFA**.
6. Dans **Ventes → Nouvelle vente**, crée `VTE-TEST` au **Magasin principal**. Ajoute **2 sacs** et enregistre. Ouvre la vente, touche **Valider la vente**, puis **Valider et enregistrer** avec le règlement en espèces de **11 000 FCFA**.
7. Ferme et rouvre QSM en restant hors ligne. Dans **Stocks**, vérifie **28 sacs** au **Magasin principal**. Dans **Caisse → Caisse principale**, retrouve l’encaissement `VTE-TEST` et son reçu.

## Vérifier la sauvegarde sur une base d’essai

1. Ouvre **Menu → Administration → Sauvegardes locales → Créer une sauvegarde**. Choisis une phrase secrète d’au moins **12 caractères**, puis enregistre le fichier `.qsmbackup`.
2. Dans une installation d’essai, ouvre **Restaurer une sauvegarde** et sélectionne le fichier. Saisis sa phrase secrète et confirme la restauration.
3. Reconnecte-toi avec le compte de la base restaurée. Vérifie de nouveau les **28 sacs** et l’encaissement de **11 000 FCFA**.

## Avancement

Le parcours a été exécuté dans l’émulateur Android avec l’APK QSM 1.12 existant, en l’absence de réseau. Le stock a évolué de **10 à 30 puis à 28 sacs**. Après fermeture et réouverture, le solde et l’encaissement de **11 000 FCFA** sont restés consultables.

La sauvegarde chiffrée a été créée et restaurée sur l’installation d’essai. Après l’ajout temporaire d’un sac, la restauration est revenue de **29 à 28 sacs** et le reçu est resté consultable.

La reproduction sur le Samsung fait partie de la validation du lot 1. [Feuille de route QSM](feuille_de_route_qsm.md)
