# Candidate QSM 1.14.0+28

Contrôle du 29 décembre 2026.

## Résultats

| Élément | Résultat |
| --- | --- |
| Version Flutter | `1.14.0+28` dans `pubspec.yaml` |
| Android | Compilation debug réussie. APK identifié dans `QSM_Prototype/output/android/QSM_1.14.0_28_Android_debug.apk`. Mise à jour réussie sur le Samsung SM-A145P avec conservation des données. |
| Windows | Compilation debug réussie avec Flutter 3.50.3 dans une copie isolée et les dépendances verrouillées. Dossier `QSM_Prototype/output/windows/QSM_1.14.0_28_debug`, contenant `qsm.exe`, les DLL et `data`. MSBuild a signalé l’avertissement MSB8029 lié au dossier temporaire de compilation. |
| Tests métier ciblés | 37 réussis, 0 échec lors de la dernière exécution Flutter, code de sortie 0. Sélection sur les imports, catalogue, achats, stock, caisse, ventes, documents, interface et résumé du crédit. |
| Retouches UI | Message de liste de ventes vide adapté au mode simple et onglets Achats défilants intégrés à l’APK. |

Une première exécution avait révélé six échecs de tests du catalogue. Le mode de formulaire des essais sans session a été corrigé. Les huit tests du catalogue ont ensuite réussi, puis la sélection finale des 37 tests a réussi.

Les livrables sont des compilations de démonstration debug. La mise à jour du téléphone a réussi. La réception complète de cette candidate sur le téléphone et l’exécution du programme Windows restent à réaliser.

L’installation Visual Studio des outils C++ et du SDK Windows a été entreprise avec l’accord du responsable. La première tentative a échoué au téléchargement de composants. La seconde a permis la détection de la chaîne C++ et la compilation Windows. L’installateur a renvoyé 3010, indiquant qu’un redémarrage Windows est requis pour terminer l’installation. Aucun redémarrage n’a été effectué automatiquement.

## Passage en bêta

**En attente.** Exécuter R01 à R13 sur chaque plateforme retenue. Démontrer la restauration sur un autre poste, vérifier impression et partage, et obtenir la validation du pilote. La signature de la décision d’architecture reste à recueillir auprès du responsable.
