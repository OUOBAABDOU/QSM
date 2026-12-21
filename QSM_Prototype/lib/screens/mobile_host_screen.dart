import 'package:flutter/material.dart';

import '../core/network/mobile_store_invitation.dart';
import '../data/mobile_store_access.dart';
import '../data/mobile_store_host.dart';
import '../data/mobile_store_protocol.dart';
import '../data/security_repository.dart';
import '../data/store_sync_repository.dart';
import '../widgets/qsm_code_image.dart';
import '../widgets/workflow_widgets.dart';

class MobileHostScreen extends StatelessWidget {
  const MobileHostScreen({super.key, required this.session});

  final QsmSession session;

  @override
  Widget build(BuildContext context) {
    final service = MobileStoreHost.instance;
    return ValueListenableBuilder(
      valueListenable: service.state,
      builder: (context, host, _) =>
          WorkflowPage<({MobileRow? profile, List<MobileRow> joins})>(
        key: ValueKey(host?.address),
        title: 'Téléphone hôte',
        load: () async {
          await session.repository.db
              .transaction((txn) => MobileStoreAccess.owner(txn, session));
          return (
            profile: await MobileStoreAccess.profile(session.repository.db),
            joins: await MobileStoreAccess.joinRequests(session),
          );
        },
        content: (context, data, reload) => workflowList([
          if (host == null)
            workflowAction('Démarrer le partage', Icons.wifi_tethering,
                () => _start(context, service, data.profile))
          else ...[
            workflowAction(
                'Afficher le QR Wi-Fi', Icons.wifi, () => _wifi(context, host)),
            workflowAction('Inviter un appareil', Icons.qr_code_2,
                () => _invite(context, service)),
            workflowAction('Arrêter le partage', Icons.stop_circle_outlined,
                () => _stop(context, service)),
          ],
        ], [
          Text(
              host == null
                  ? 'Point d’accès local arrêté'
                  : 'Point d’accès local actif',
              style: Theme.of(context).textTheme.titleMedium),
          if (data.profile case final profile?) Text(profile['name'] as String),
          if (host != null) ...[
            Text('Réseau Wi-Fi · ${host.ssid}'),
            SelectableText(host.address),
            const Text(
                'Le propriétaire peut inviter chaque appareil avec son compte.'),
          ],
          if (data.joins.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text('Connexions à valider',
                style: Theme.of(context).textTheme.titleMedium),
            for (final join in data.joins)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.phonelink_lock_outlined),
                title: Text(join['device_name'] as String),
                subtitle: Text(
                    'Compte · ${join['username']} (${join['display_name']})'),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Valider la connexion',
                      icon: const Icon(Icons.check_circle_outline),
                      onPressed: () =>
                          _decide(context, reload, join, approve: true),
                    ),
                    IconButton(
                      tooltip: 'Refuser la connexion',
                      icon: const Icon(Icons.cancel_outlined),
                      onPressed: () =>
                          _decide(context, reload, join, approve: false),
                    ),
                  ],
                ),
              ),
          ],
        ]),
      ),
    );
  }

  Future<void> _start(
      BuildContext context, MobileStoreHost service, MobileRow? profile) async {
    var name = profile?['name'] as String? ?? 'Magasin QSM';
    final started = await workflowForm(
        context,
        'Démarrer le partage local',
        [
          if (profile == null)
            workflowText('Nom du magasin', (value) => name = value,
                initial: name, required: true)
          else
            Text(name),
          const Text(
              'Ce téléphone hébergera le catalogue et le stock commun à partir de sa base locale.'),
          const Text(
              'Les autres téléphones rejoindront son point d’accès Wi-Fi.'),
        ],
        () => service.start(session, name),
        permission: MobileStoreAccess.permission,
        submitLabel: 'Démarrer');
    if (!started || !context.mounted) return;
    try {
      await StoreSyncRepository(session, forCash: false)
          .synchronize(automatic: true);
    } catch (error) {
      if (context.mounted) workflowError(context, error);
    }
  }

  Future<void> _wifi(BuildContext context, MobileHostState host) =>
      workflowDetails(context, 'Rejoindre le Wi-Fi du magasin', [
        _image(
          MobileStoreInvitation.wifi(host.ssid, host.password),
          'QR du point d’accès Wi-Fi',
        ),
        SelectableText(host.ssid),
        SelectableText(host.password),
      ]);

  Future<void> _invite(BuildContext context, MobileStoreHost service) async {
    try {
      final employees = await MobileStoreAccess.employees(session);
      if (!context.mounted) return;
      if (employees.isEmpty) {
        throw StateError(
            'Crée un compte Caissier ou Magasinier dans Administration.');
      }
      var login = employees.first;
      ({MobileStoreInvitation invitation, DateTime expiry})? result;
      final created = await workflowForm(context, 'Inviter un appareil', [
        workflowSelect(
            'Compte du magasin',
            {for (final employee in employees) employee: employee},
            (value) => login = value!,
            initial: login),
      ], () async {
        result = await service.invite(session, login);
      },
          permission: MobileStoreAccess.permission,
          submitLabel: 'Afficher le QR');
      if (!created || !context.mounted || result == null) return;
      final issued = result!;
      await workflowDetails(context, 'Invitation QSM', [
        _image(issued.invitation.encode(), 'QR d’association au magasin QSM'),
        Text('Compte · ${issued.invitation.login}'),
        const Text('Code valable 15 minutes pour un appareil.'),
        const Text(
            'Sur l’autre téléphone, ouvre QSM et touche « Rejoindre un magasin par QR » à l’écran de connexion.'),
      ]);
    } catch (error) {
      if (context.mounted) workflowError(context, error);
    }
  }

  Future<void> _decide(
      BuildContext context, VoidCallback reload, MobileRow join,
      {required bool approve}) async {
    try {
      if (approve) {
        await MobileStoreAccess.approveJoin(session, join['id'] as String);
      } else {
        await MobileStoreAccess.denyJoin(session, join['id'] as String);
      }
      reload();
    } catch (error) {
      if (context.mounted) workflowError(context, error);
    }
  }

  Future<void> _stop(BuildContext context, MobileStoreHost service) async {
    await workflowForm(
        context,
        'Arrêter le partage ?',
        [
          const Text(
              'Les téléphones transmettront leurs opérations lors de la prochaine connexion au magasin.'),
        ],
        service.stop,
        permission: MobileStoreAccess.permission,
        submitLabel: 'Arrêter');
  }

  Widget _image(String value, String description) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 300),
          child: QsmCodeImage(
              value: value, description: description, square: true),
        ),
      );
}
