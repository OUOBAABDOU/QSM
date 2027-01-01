import 'package:flutter/material.dart';

import '../core/format/qsm_money_formatter.dart';
import '../data/money.dart';
import '../data/store_sync_repository.dart';
import 'password_field.dart';
import 'save_dialog.dart';
import 'workflow_widgets.dart';

class StoreSyncPanel extends StatelessWidget {
  const StoreSyncPanel(
      {super.key,
      required this.status,
      required this.repository,
      required this.reload});

  final StoreSyncStatus status;
  final StoreSyncRepository repository;
  final VoidCallback reload;

  @override
  Widget build(BuildContext context) {
    final needsReview = status.issues.isNotEmpty;
    final (label, icon) = needsReview
        ? ('À valider', Icons.warning_amber_outlined)
        : status.pending > 0 || status.lastSync == null
            ? ('En attente', Icons.sync_outlined)
            : ('Synchronisé', Icons.check_circle_outline);
    final lastSync = status.lastSync;
    final theme = Theme.of(context);
    final color =
        needsReview ? theme.colorScheme.error : theme.colorScheme.primary;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Wrap(
              spacing: 12,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Icon(icon, color: color, size: 20),
                Text('Journal du magasin · $label',
                    style: theme.textTheme.titleSmall?.copyWith(color: color)),
                if (status.pending > 0) Text('${status.pending} à envoyer'),
                if (status.review > 0) Text('${status.review} à vérifier'),
              ]),
          Text(lastSync == null
              ? 'Première synchronisation en attente'
              : 'Dernière synchronisation le ${_time(context, lastSync)}'),
          if (status.automatic) const Text('Reprise automatique active'),
          Wrap(spacing: 8, children: [
            if (status.ready)
              TextButton.icon(
                  onPressed: () => _synchronize(context),
                  icon: const Icon(Icons.sync),
                  label: Text(status.automatic
                      ? 'Synchroniser'
                      : 'Activer la reprise')),
            if (needsReview)
              TextButton(
                  onPressed: () => workflowDetails(context, 'À valider', [
                        for (final issue in status.issues) Text(issue),
                      ]),
                  child: const Text('Voir les détails')),
          ]),
        ]),
      ),
    );
  }

  Future<void> _synchronize(BuildContext context) async {
    if (status.automatic) {
      try {
        await repository.synchronize();
      } catch (error) {
        workflowError(context, error);
      } finally {
        if (context.mounted) reload();
      }
      return;
    }
    final link = status.link!;
    var password = '';
    var attempted = false;
    await workflowForm(context, 'Activer la reprise automatique', [
      Text('${link.storeName} · ${link.login}'),
      const Text(
          'QSM reprendra les opérations en attente dès qu’il retrouvera l’hôte du magasin.'),
      storeServerPassword((value) => password = value),
    ], () async {
      attempted = true;
      try {
        await repository.synchronize(password: password);
      } finally {
        password = '';
      }
    },
        permission: repository.permission,
        submitLabel: 'Activer et synchroniser');
    if (attempted && context.mounted) reload();
  }
}

Widget storeServerPassword(ValueChanged<String> save) => QsmPasswordField(
      labelText: 'Mot de passe du serveur',
      validator: requiredText,
      onSaved: (value) => save(value!),
    );

class StoreSharedPayment extends StatelessWidget {
  const StoreSharedPayment(this.payment,
      {super.key, this.currencyCode = 'XOF'});

  final Map<String, Object?> payment;
  final String currencyCode;

  @override
  Widget build(BuildContext context) {
    final amount = QsmMoneyFormatter.formatMinor(
        payment['amount_minor'] as int,
        currencyCode: currencyCode);
    final date =
        _time(context, DateTime.parse(payment['accepted_at'] as String));
    final method = paymentMethods[payment['method']]!;
    return ListTile(
      leading: const Icon(Icons.receipt_long_outlined),
      title: Text(amount),
      subtitle: Text(
          "${payment['reference']} · $method\n${payment['actor']} · $date"),
    );
  }
}

String _time(BuildContext context, DateTime timestamp) {
  final local = timestamp.toLocal();
  final strings = MaterialLocalizations.of(context);
  return '${strings.formatShortDate(local)} à ${strings.formatTimeOfDay(TimeOfDay.fromDateTime(local))}';
}
