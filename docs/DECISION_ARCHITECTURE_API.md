# Décision d’architecture — API serveur

## Décision proposée

Conserver **FastAPI** pour l’API QSM et ne pas engager de migration vers Django REST Framework.

**État : choix confirmé par le demandeur dans cette conversation.** Le cahier des charges nomme Django REST Framework. Cette confirmation autorise le projet à conserver FastAPI. Le nom et la fonction du signataire formel n’ayant pas été fournis, la zone de validation ci-dessous reste disponible pour consigner l’approbation du responsable du cahier des charges.

## Justification

- Le dépôt contient déjà un serveur FastAPI, des modèles SQLAlchemy, des migrations Alembic et PostgreSQL.
- Le client Flutter et le serveur disposent déjà de parcours connectés. Garder FastAPI évite de réécrire ces interfaces et de migrer les données uniquement pour changer de framework.
- Les besoins identifiés (API HTTP, validation, authentification, permissions, migrations et documentation OpenAPI) peuvent être développés dans le socle actuel.
- Les ressources peuvent ainsi être consacrées aux lacunes métier, à la sécurité, aux rapports et à la recette de synchronisation.

Cette décision ne dispense pas de structurer les routes par domaine, de maintenir les contrats API, de contrôler les droits côté serveur ni de tester les migrations et les reprises hors ligne.

## Conséquences et conditions

- FastAPI, SQLAlchemy, Alembic et PostgreSQL deviennent la référence d’implémentation serveur.
- Les routes et schémas existants doivent être documentés et versionnés; toute évolution doit préserver la compatibilité du client ou prévoir une version d’API.
- La sécurité, l’observabilité, les sauvegardes, les tests de concurrence et les tests de synchronisation restent des travaux requis quel que soit le framework.
- Si la dérogation est refusée, il faudra planifier une migration vers Django REST Framework, avec inventaire des routes, stratégie de compatibilité, migration contrôlée des données et recette.

## Validation

Responsable du cahier des charges : ______________________________

Décision : ☒ Maintien de FastAPI confirmé par le demandeur  ☐ Refusée — migration à planifier

Date : ____________________    Référence de validation : ____________________
