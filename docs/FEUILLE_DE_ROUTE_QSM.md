# Feuille de route QSM

Référence de départ `1.13.0+27`. La prochaine cible est la bêta pilote `v1.14`. Les étapes suivantes portent les noms de stable commerciale `v1.0` et évolutions futures `v2.0` dans la feuille de route proposée.

## 1. Les six piliers

| Pilier | Bêta pilote v1.14 | Stable commerciale v1.0 | Évolutions v2.0 |
| --- | --- | --- | --- |
| Exactitude métier | Valider R02 à R12 avec données chiffrées sur ventes, crédit, retours, caisse et stock | Avoirs formels, immutabilité des pièces validées, règles carton/pièce figées | Tarifs multiples, remises avancées, lots et séries intégrés, comptabilité étendue |
| Zéro perte de données | Prouver la sauvegarde locale et la restauration sur un autre poste | Rappel de sauvegarde, export externe simple, migrations SQLite testées | Sauvegarde cloud automatique et reprise multi-appareils |
| UX au comptoir | Inclure les deux retouches UI, valider Android et Windows, tester avec un commerçant | Vente en moins de 30 s, raccourcis Windows et messages d’erreur CSV/XLSX clairs | Scan avancé, modes caisse dédiés et personnalisation |
| Sécurité et traçabilité | Validation des rôles de base et du mode Commerce par défaut | PIN et journal d’audit non modifiable | Multi-boutiques, droits fins et historique centralisé |
| Documents et conformité | PDF lisibles, partage Android et impression de test validés | Tickets 58/80 mm et A4, mentions locales validées | Envoi automatisé et modèles personnalisables |
| Qualité et livraison | Relancer les suites, identifier les builds Android et Windows, obtenir la signature de la décision API | Build signé automatisé, installateur Windows, guide et suivi des bugs | API de production et synchronisation multi-appareils résiliente |

Cette feuille de route complète le [cahier des charges Commerce](CAHIER_DES_CHARGES_BETA_COMMERCE.md). Elle conserve les priorités P0 et P1 de la réception. Les fonctionnalités avancées déjà présentes restent conservées et accessibles selon le mode prévu.

## 2. État de départ

- Le code déclare `1.13.0+27`. Le mode Commerce automatique a été compilé et installé sur le Samsung SM-A145P. L’accueil et l’écran Ventes ont été observés.
- Deux retouches de présentation effectuées après cette compilation restent à intégrer aux prochains builds. Elles concernent le message de liste de ventes vide et le défilement des onglets Achats.
- Une sélection de 35 tests métier et deux tests ciblés supplémentaires ont réussi. La suite complète doit être relancée sur l’état final du code.
- La restauration sur un autre poste et la recette chiffrée complète restent ouvertes. La recette Windows reste ouverte.
- La décision de maintien de FastAPI est documentée et confirmée par le demandeur. La signature du responsable reste à obtenir dans [la fiche de décision](DECISION_ARCHITECTURE_API.md).

Voir le [rapport complet](RAPPORT_COMPLET_PROJET_QSM.md) et la [fiche R01 à R13](recette_beta/RECETTE_DEMARRAGE.md) pour les preuves et limites.

## 3. Passage à la bêta pilote v1.14

**Décision actuelle : en attente.**

La candidate `1.14.0+28` dispose d’un [APK debug installé sur le Samsung, d’un build Windows debug et de 37 tests métier ciblés réussis](recette_beta/CANDIDATE_1_14_0.md). La réception matérielle complète reste ouverte.

- [x] Compiler les deux retouches dans les builds Android et Windows identifiés.
- [ ] Relancer les suites automatisées sur la version retenue.
- [ ] Réussir les scénarios applicables R01 à R13 sur chaque plateforme annoncée, sans écart inexpliqué de stock, caisse, crédit ou retour.
- [ ] Démontrer une restauration de copie de test sur un autre poste compatible.
- [ ] Valider les PDF, le partage Android et l’impression de test.
- [ ] Faire signer la décision d’architecture API par le responsable.
- [ ] Faire valider la fiche de réception par le propriétaire pilote.

## 4. Passage de la bêta à la stable commerciale

**Décision à prendre après le pilote.**

- [ ] Terminer deux semaines d’essais dans deux à trois quincailleries.
- [ ] Corriger et re-tester tous les blocages et écarts de calcul. Vérifier l’absence de perte de données constatée pendant les essais.
- [ ] Observer un commerçant vendre, encaisser, effectuer un retour et sauvegarder en autonomie.
- [ ] Valider devise, taxes éventuelles et mentions des documents avec un professionnel local compétent.
- [ ] Livrer les éléments propres à la stable indiqués dans le tableau des six piliers.

## 5. Passage aux évolutions v2.0

**Décision à prendre après stabilisation du socle local.**

- [ ] Confirmer la stabilité du fonctionnement mono-poste chez les premiers utilisateurs.
- [ ] Réceptionner séparément la synchronisation sur deux appareils, avec coupures réelles et modifications concurrentes.
- [ ] Prioriser les fonctions avancées selon les besoins observés chez les clients.

## 6. Suivi des retours

Pour chaque retour, noter la date, la version, la plateforme, le scénario, le résultat attendu, le résultat constaté et l’impact. Classer le retour en blocage, erreur de calcul, difficulté d’usage ou demande de fonction. Consigner la correction et le résultat du nouvel essai avant de clôturer le retour.
