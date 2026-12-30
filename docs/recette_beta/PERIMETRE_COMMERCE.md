# Application du périmètre Commerce

Le document fourni correspond au [cahier des charges de référence](../CAHIER_DES_CHARGES_BETA_COMMERCE.md). La réception porte sur un commerce, un poste et un emplacement principal.

## Décisions de travail

- Traiter F01 à F13 et leurs règles métier. Corriger en priorité les écarts de stock et de caisse ainsi que les blocages.
- Utiliser le mode simplifié pour les essais du parcours courant. Il affiche les actions de vente, d’ajout de produit, d’approvisionnement et de consultation de la journée.
- Le mode Commerce simplifié est sélectionné par défaut pour chaque utilisateur, y compris sur une installation existante. Les anciennes préférences avancées ne sont pas appliquées lorsque l’accès avancé est désactivé.
- Les devis, réservations, tarifs multiples, transferts et règlements mixtes sont masqués dans le parcours simple. Les opérations historiques nécessitant une traçabilité par lot ou série restent disponibles en mode avancé.
- Les fonctions avancées et leurs données sont conservées. Leur accès est désactivé par défaut. Un compte disposant du droit de gestion des paramètres peut l’autoriser dans le profil de l’activité. Le choix du mode avancé devient alors disponible pour ce compte. Les modules complémentaires restent masqués en mode simplifié.
- Reporter la synchronisation multi-appareils et les transferts entre dépôts. Masquer les chantiers, lots, séries, réservations, tarifs multiples et paiements mixtes avancés dans le parcours simple. Vérifier chaque masquage sur appareil avant réception.
- Ne pas ajouter de modules hors périmètre pendant le pilote.

## État de réception

Les [résultats automatisés](RESULTATS_AUTOMATISES.md) servent de preuve partielle. La fiche [R01 à R13](RECETTE_DEMARRAGE.md) reste la référence pour les essais sur chaque plateforme annoncée.

Sur le Samsung, l’installation de QSM 1.13.0+27 et l’affichage de l’accueil simplifié ont été observés. Le parcours complet avec transactions de démonstration reste à exécuter sur téléphone. Windows reste à valider séparément.

Avant diffusion, confirmer la plateforme principale, la devise, le crédit, les conversions et les mentions locales avec le pilote. Faire valider les obligations fiscales et comptables par un professionnel local.
