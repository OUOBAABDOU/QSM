import 'package:flutter/material.dart';

class PrivacyRulesScreen extends StatelessWidget {
  const PrivacyRulesScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Confidentialité et règles d’usage')),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: const [
                Card(
                  child: Padding(
                    padding: EdgeInsets.all(18),
                    child: Text(
                      'QSM aide à gérer les produits, le stock, les ventes, les paiements et les contacts. Cette page explique les règles de base. Le commerçant reste responsable des données de son magasin et doit compléter sa notice de confidentialité avec ses propres coordonnées et durées de conservation.',
                    ),
                  ),
                ),
                _PolicySection(
                  title: 'Données du magasin',
                  icon: Icons.storage_outlined,
                  children: [
                    'QSM peut contenir des informations sur les clients, fournisseurs, employés, ventes, crédits, paiements et opérations de stock.',
                    'Collecte uniquement les informations nécessaires au commerce. N’enregistre pas de données de santé, biométriques, opinions, identifiants nationaux ou autres données sensibles dans les notes libres.',
                    'Les données restent sur l’appareil en mode local. Si la synchronisation est configurée, elles peuvent être partagées avec les appareils autorisés et l’hôte du magasin. Vérifie l’emplacement du serveur et les transferts éventuels avant d’activer un service hébergé.',
                  ],
                ),
                _PolicySection(
                  title: 'Information des clients et de l’équipe',
                  icon: Icons.info_outline,
                  children: [
                    'Le commerçant informe les personnes de l’identité du responsable, des finalités, des données collectées, des destinataires, des durées de conservation et de la manière d’exercer leurs droits.',
                    'Les personnes peuvent demander l’accès ou la rectification de leurs données et exercer les autres droits prévus par la loi. Oriente ces demandes vers le responsable du magasin et consigne leur traitement.',
                    'La gestion d’une vente ou d’une obligation légale ne doit pas être confondue avec la prospection. Les messages publicitaires nécessitent une autorisation distincte et révocable.',
                  ],
                ),
                _PolicySection(
                  title: 'Comptes et permissions',
                  icon: Icons.admin_panel_settings_outlined,
                  children: [
                    'Chaque personne utilise son propre compte. Ne partage pas ton mot de passe et verrouille l’appareil lorsque tu le quittes.',
                    'Le propriétaire attribue uniquement les permissions nécessaires au poste, vérifie régulièrement les accès et désactive immédiatement les comptes qui ne sont plus utilisés.',
                    'Par défaut, un caissier ne peut pas autoriser une vente à crédit. Le propriétaire peut accorder cette permission séparément dans « Permissions des rôles ».',
                    'Les accès au journal d’audit, aux rapports financiers, aux exports, aux réglages et aux sauvegardes sont réservés aux rôles qui en ont besoin.',
                  ],
                ),
                _PolicySection(
                  title: 'Ventes, caisse et stock',
                  icon: Icons.receipt_long_outlined,
                  children: [
                    'Ouvre une session de caisse avant d’encaisser; saisis le fond réel et clôture-la avec le comptage réel. Signale et justifie tout écart.',
                    'Ne supprime pas une opération validée pour masquer une erreur. Utilise une annulation, un retour ou une correction autorisée, avec un motif et une trace.',
                    'Toute correction de stock, remise exceptionnelle, dépense ou retour doit être justifié et réalisé par une personne autorisée.',
                  ],
                ),
                _PolicySection(
                  title: 'Sauvegardes et incidents',
                  icon: Icons.backup_outlined,
                  children: [
                    'Fais des sauvegardes régulières, protège leur mot de passe et teste la restauration sur un appareil maîtrisé.',
                    'En cas de perte d’appareil, d’accès non autorisé, de divulgation ou de perte de données, révoque les accès concernés, préserve les éléments utiles et contacte rapidement le responsable du traitement.',
                    'Le responsable vérifie auprès de l’ARCOD les formalités applicables et les délais de notification d’un incident selon son niveau de risque.',
                  ],
                ),
                _PolicySection(
                  title: 'Facturation et comptabilité',
                  icon: Icons.gavel_outlined,
                  children: [
                    'Les factures et justificatifs doivent être exportés, sauvegardés et conservés selon les règles comptables et fiscales applicables au commerce.',
                    'QSM ne vaut pas à lui seul certification fiscale. Avant d’utiliser ses factures pour une obligation de facturation électronique certifiée, vérifie l’homologation et les exigences SECeF applicables auprès de la DGI.',
                  ],
                ),
                SizedBox(height: 12),
                Text(
                  'Avant la mise en production, complète une notice propre au magasin avec son identité, son contact confidentialité, ses durées de conservation, ses destinataires et ses éventuels prestataires d’hébergement ou de synchronisation.',
                ),
              ],
            ),
          ),
        ),
      );
}

class _PolicySection extends StatelessWidget {
  const _PolicySection({
    required this.title,
    required this.icon,
    required this.children,
  });

  final String title;
  final IconData icon;
  final List<String> children;

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Icon(icon),
                const SizedBox(width: 10),
                Expanded(
                    child: Text(title,
                        style: Theme.of(context).textTheme.titleMedium)),
              ]),
              const SizedBox(height: 12),
              for (final text in children) ...[
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text('• $text'),
                ),
              ],
            ],
          ),
        ),
      );
}
