# Cahier des charges technique
## Configuration personnalisable par activité - QSM
Version de travail 1.0 | Référence pour un développement ultérieur

### 1. Objet et statut
Permettre au propriétaire d’un commerce de choisir une configuration proposée par QSM, de la modifier ou de saisir ses propres paramètres, puis de les valider. Les paramètres sont administrables depuis l’application sans modification du code.

Ce document spécifie une cible à développer et à réceptionner. Il complète le cahier des charges QSM par sprints et USMS V2.1. La couverture actuelle doit être vérifiée dans le dépôt avant toute réalisation. La quincaillerie est le profil pilote. Les autres profils proposés sont alimentation, vêtements, électronique et « Autre activité ».

### 2. Périmètre
- Inclure le choix initial du profil, les propositions modifiables, la saisie libre contrôlée, l’aperçu, la validation et la modification ultérieure.
- Configurer identité du commerce, catégories, unités, conversions, seuils, champs produits simples, tarifs disponibles, coordonnées des documents et visibilité des modules disponibles.
- Prévoir des permissions et une trace des changements. Conserver les opérations et données historiques lors d’un changement de profil.
- Traiter variantes, lots, séries, péremption et multi-dépôts comme capacités sectorielles conditionnelles. Les activer seulement si le module correspondant est disponible et réceptionné.
- Exclure de ce lot la création de moteurs comptables, de paiement, de production ou de synchronisation. Les spécifications de ces modules restent séparées.

### 3. Principes de fonctionnement
- Un profil fournit des valeurs initiales. L’utilisateur autorisé peut les garder, les modifier ou en ajouter.
- « Autre activité » ouvre une configuration libre avec le minimum requis pour démarrer.
- Une proposition reste un brouillon jusqu’à la validation explicite. Aucun paramètre actif ne change lors de la simple sélection.
- Changer de profil affiche un aperçu des différences. Aucune suppression, conversion de stock ou modification de prix historique n’est implicite.
- La visibilité d’un menu ne donne aucun droit. Les permissions sont contrôlées lors de chaque action.

---PAGE---
## Parcours utilisateur
### 4. Premier démarrage
1. Saisir le nom du commerce, la langue et la devise. Les coordonnées et le logo sont facultatifs.
2. Choisir un profil dans une liste avec une description courte, ou sélectionner « Autre activité ».
3. Afficher les catégories, unités, champs et modules proposés. Identifier les options indisponibles ou conditionnelles.
4. Permettre d’ajouter, renommer ou retirer une proposition non utilisée. Valider les conversions et les champs obligatoires.
5. Présenter un récapitulatif. Le bouton « Valider ma configuration » applique les paramètres en une transaction.
6. Ouvrir l’accueil. Les paramètres sont retrouvés au redémarrage.

### 5. Modification ultérieure
Depuis Paramètres > Configuration de l’activité, l’administrateur ouvre la configuration active. Les changements sont préparés en brouillon. L’aperçu distingue ajouts, modifications, éléments utilisés et options à conserver.

Si le profil change, proposer les nouvelles valeurs sans écraser automatiquement les personnalisations. Permettre de sélectionner les propositions à ajouter. Les éléments déjà utilisés restent accessibles ou archivés selon leur état. Demander une confirmation avant application.

### 6. Annulation et erreurs
- Annuler ou quitter le brouillon ne modifie pas la configuration active. Si un brouillon persistant est retenu, proposer de le reprendre ou de l’abandonner.
- En cas d’erreur, afficher le champ et le motif. Conserver les saisies pour correction.
- En cas d’échec de sauvegarde, annuler la transaction et conserver la version active. Une nouvelle tentative ne crée pas de doublon.
- Si deux administrateurs modifient la même version, signaler le conflit et demander de recharger les paramètres avant validation.

### 7. Exemple au comptoir
Une quincaillerie sélectionne « Quincaillerie », conserve Outils et Visserie, ajoute Peinture et crée « Bidon 5 L ». La conversion vers le litre est définie sur le produit concerné. Après validation, les catégories apparaissent lors de la création d’un article. Un changement ultérieur de profil conserve les ventes et quantités déjà enregistrées.

---PAGE---
## Paramètres configurables
### 8. Identité et interface
- Nom du commerce, coordonnées, logo facultatif, langue et devise. La devise utilisée par des pièces validées ne doit pas être changée rétroactivement.
- Mode simple ou avancé et menus visibles parmi les modules disponibles. La préférence d’interface peut être propre à l’utilisateur.
- Indicateurs et alertes proposés selon le rôle. Les données sensibles restent soumises aux permissions.

### 9. Catalogue
- Catégories et sous-catégories si le modèle les prend en charge. Nom requis, espace et casse normalisés pour détecter les doublons.
- Unités de stock, achat et vente. Chaque conversion précise unité source, unité cible et facteur positif pour un produit ou une unité compatible.
- Seuils minimum et maximum par produit. Le maximum, s’il est renseigné, doit être supérieur ou égal au minimum.
- Champs supplémentaires simples avec libellé, type texte, nombre, date ou liste, obligation et valeurs autorisées. Définir les limites de longueur et de précision.
- Un champ déjà utilisé ne peut pas changer de type sans procédure de migration explicite. Archiver un champ conserve ses anciennes valeurs.

### 10. Tarifs et documents
Configurer les prix disponibles, par exemple détail et gros, si le moteur tarifaire est réceptionné. Les règles de remise sont soumises aux droits. Les changements ne modifient pas les prix des ventes validées.

Les documents utilisent l’identité, le logo et les coordonnées autorisés. Prévisualiser un reçu ou une facture avant validation. Les mentions obligatoires dépendent du pays et doivent être validées localement.

### 11. Modules
Le propriétaire peut afficher les modules disponibles et autorisés, notamment crédit, caisse, achats, lots ou séries. Une désactivation qui rendrait une opération existante inaccessible doit être refusée ou proposer un accès de consultation et de clôture. Les mécanismes indispensables à la cohérence du stock restent actifs.

---PAGE---
## Règles de gestion
### 12. Contrôles des données
- RG-C01 : un profil est un modèle de valeurs initiales versionné. Une mise à jour du modèle ne remplace pas les choix d’un commerce existant.
- RG-C02 : nom de catégorie et code d’unité sont uniques dans leur périmètre après normalisation. Un identifiant stable relie les objets.
- RG-C03 : une conversion est strictement positive et compatible avec l’unité de stock. Rejeter une conversion circulaire incohérente ou ambiguë.
- RG-C04 : modifier une conversion utilisée ne recalcule jamais les mouvements historiques. La nouvelle valeur s’applique aux opérations futures après confirmation.
- RG-C05 : archiver une catégorie ou unité utilisée interdit de nouvelles affectations selon la règle choisie et préserve les références historiques.
- RG-C06 : un changement de devise après opérations validées est bloqué dans ce lot. Une migration monétaire exige une spécification distincte.

### 13. Cohérence des opérations
- RG-C07 : les champs obligatoires nouveaux s’appliquent aux créations futures. Pour les produits existants, proposer un complément guidé avant de bloquer leur modification.
- RG-C08 : l’application de la configuration est atomique. En cas d’erreur, aucun changement partiel n’est enregistré.
- RG-C09 : une désactivation de module ne supprime aucune donnée. Les opérations dépendantes doivent rester consultables et clôturables par les personnes autorisées.
- RG-C10 : les valeurs historiques des ventes, achats, mouvements et documents sont conservées avec les unités et montants applicables à leur validation.

### 14. Droits et audit
Le propriétaire ou un administrateur doté du droit de configuration valide les changements. Un vendeur peut consulter les paramètres nécessaires à sa tâche selon ses droits. Les permissions sont vérifiées dans le service local et côté serveur pour les appels connectés.

Journaliser auteur, date, version précédente, version nouvelle et nature des changements. Éviter de consigner des secrets ou des données personnelles inutiles. Réserver la consultation du journal aux rôles autorisés.

---PAGE---
## Modèle de données et intégration
### 15. Objets logiques proposés
- Profil métier : identifiant, libellé, version, description, paramètres proposés et capacités requises.
- Configuration du commerce : identifiant du commerce, profil d’origine, version de configuration, état actif, paramètres et date de validation.
- Catégorie et unité : identifiant stable, libellé, état actif ou archivé, références aux produits.
- Conversion : produit ou contexte compatible, unité source, unité cible, facteur et date d’effet.
- Définition de champ : identifiant stable, libellé, type, obligation, options et état. Valeur de champ liée au produit et à sa définition.
- Journal de changement : acteur, date, version et résumé des différences.

Ces objets sont conceptuels. Vérifier les tables et services existants avant de créer des structures supplémentaires. Les relations doivent préserver les identifiants et historiques actuels.

### 16. Architecture
Le client Flutter utilise SQLite pour le fonctionnement local. Réutiliser les composants existants de paramètres et de catalogue. Les migrations doivent être versionnées et testées sur une copie de base.

Pour le pilote connecté FastAPI et PostgreSQL, définir des contrats de lecture, prévisualisation et validation avec contrôle des droits et de version côté serveur. La synchronisation des paramètres fait l’objet d’une recette dédiée avant usage simultané.

### 17. Contrats et erreurs
Une validation transmet la version attendue et les changements sélectionnés. Le service vérifie le schéma, les droits, les dépendances et la version. Il renvoie la configuration enregistrée ou des erreurs par champ. Un conflit de version ne doit pas écraser les changements d’un autre utilisateur.

Les profils livrés doivent être versionnés. Une nouvelle version peut être proposée à l’administrateur avec un aperçu. Les sauvegardes et restaurations incluent la configuration et ses références.

---PAGE---
## Profils et exemples
### 18. Propositions initiales
- Quincaillerie : outils, visserie, plomberie, peinture. Unités pièce, carton, mètre et kilogramme. Champs marque et matière si retenus.
- Alimentation : épicerie, boissons, produits frais. Unités pièce, kilogramme et litre. Lots et péremption seulement après réception des fonctions correspondantes.
- Vêtements : vêtements, chaussures, accessoires. Tailles et couleurs comme variantes si le moteur de variantes est disponible.
- Électronique : appareils, accessoires et pièces. Marque et modèle. Numéro de série uniquement avec un suivi unitaire validé.
- Autre activité : configuration minimale, catégories et unités saisies par le propriétaire. Exiger une unité de stock et les paramètres nécessaires aux opérations activées.

### 19. Exemples de saisie
Le propriétaire ajoute la catégorie « Peinture » et l’unité « Bidon 5 L ». Pour une peinture stockée en litres, il définit 1 bidon = 5 litres. Pour un autre produit conditionné en bidon de 20 litres, créer une conversion adaptée au produit.

Un commerçant de vêtements peut demander les champs « Taille » et « Couleur ». Si ces valeurs déterminent un stock distinct par combinaison, utiliser le module de variantes après validation. Un champ descriptif seul ne crée pas de stock séparé.

### 20. Limites sectorielles
Un profil ne garantit pas une conformité réglementaire. La pharmacie, les denrées sensibles et les activités réglementées exigent une analyse dédiée des obligations, de la traçabilité et des contrôles. Ne pas activer de fonctions sectorielles incomplètes.

---PAGE---
## Découpage de réalisation
### 21. Sprint C0 - Cadrage
Comparer les réglages existants à ces exigences. Lister les profils prioritaires, les écarts et les décisions ouvertes. Livrer une matrice de couverture et des données fictives. Acceptation si chaque exigence possède un statut et une preuve ou une action restante.

### 22. Sprint C1 - Choix et validation
Créer ou compléter le parcours de premier démarrage, le profil « Autre activité », l’aperçu et la validation. Ajouter les droits et les contrôles de version nécessaires. Acceptation si les choix persistent après redémarrage et si l’annulation ne modifie rien.

### 23. Sprint C2 - Catalogue configurable
Permettre la création et l’archivage de catégories, unités, conversions et champs simples. Tester les doublons, facteurs invalides et références existantes. Acceptation si un bidon de 5 litres ajoute 5 litres et si l’historique reste inchangé après modification de conversion.

### 24. Sprint C3 - Modules et documents
Configurer les modules disponibles, les tarifs autorisés et les coordonnées des documents. Préserver les accès nécessaires aux dossiers existants. Acceptation si le PDF reprend les coordonnées validées et si masquer un module ne contourne aucun droit.

### 25. Sprint C4 - Réception et déploiement
Tester deux profils sur données fictives, une migration de base, une sauvegarde et une restauration. Vérifier Android et Windows annoncés. Livrer rapport de recette, guide et procédure de retour arrière. Les extensions sectorielles avancées et la synchronisation nécessitent une réception séparée.

Les sprints C0 à C4 sont des lots proposés pour ce module. Les rattacher aux sprints QSM existants après l’audit. Leur durée dépend des écarts et de la capacité de l’équipe.

---PAGE---
## Recette et décision
### 26. Scénarios d’acceptation
- AC01 : sélectionner Quincaillerie, modifier une catégorie, ajouter une unité et valider. Après redémarrage, retrouver les choix.
- AC02 : sélectionner Autre activité et saisir une configuration minimale. Refuser la validation si l’unité obligatoire manque.
- AC03 : modifier puis annuler un brouillon. Vérifier que la version active et les données restent identiques.
- AC04 : changer de profil après une vente. Vérifier stock, prix historiques, documents et droits inchangés.
- AC05 : saisir un facteur nul ou négatif, une catégorie en double et un champ obligatoire vide. Vérifier les messages par champ.
- AC06 : tenter de modifier les paramètres avec un rôle sans droit. Vérifier le refus dans l’interface et dans le service.
- AC07 : archiver une catégorie utilisée. Vérifier la consultation des anciens produits et la règle applicable aux nouvelles affectations.
- AC08 : simuler un échec de sauvegarde ou un conflit de version. Vérifier l’absence de changement partiel et de doublon.

### 27. Conditions de livraison
Pour chaque test, consigner version, plateforme, données, résultat attendu, résultat constaté et preuve. Bloquer la livraison si une configuration modifie des historiques, autorise une action interdite ou laisse un état partiel.

Livrer les écrans, services, migrations utiles, tests automatisés, guide utilisateur et procédure de restauration. Documenter les capacités disponibles et celles reportées. Le responsable du produit valide la réception.

### 28. Décisions à confirmer
Valider les profils initiaux, les types de champs, les modules effectivement activables, les règles de changement de devise et les plateformes cibles. Références complémentaires dans le dépôt : cahier des charges QSM par sprints, USMS V2.1 et décision d’architecture API.
