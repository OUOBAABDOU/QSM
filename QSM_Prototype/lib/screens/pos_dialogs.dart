import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../data/money.dart';
import '../data/mobile_store_scope.dart';
import '../data/pos_repository.dart';
import '../data/cash_repository.dart';
import '../widgets/save_dialog.dart';
import '../widgets/workflow_widgets.dart';

class PosDialogs {
  PosDialogs(this.repository, {this.simplified = false});
  final PosRepository repository;
  final bool simplified;

  Future<bool> checkout(BuildContext context, DatabaseRow document) async {
    var sessions = await repository.openSessions();
    var options = _cashOptions(sessions, document['location_id']);
    final credit = document['payment_mode'] == 'CREDIT';
    final guestCredit = credit &&
        await MobileStoreScope.of(repository.session.repository.db) ==
            MobileStoreScope.guest;
    if (!context.mounted) return false;
    if (options.isEmpty) {
      final cash = CashRepository(repository.session.repository.db);
      final registers = (await cash.registers())
          .where((row) =>
              row['location_id'] == null ||
              row['location_id'] == document['location_id'])
          .toList();
      if (!context.mounted) return false;
      if (registers.isEmpty) {
        throw StateError(
            'Aucune caisse active pour cet emplacement. Crée d’abord une caisse dans le module Caisse.');
      }
      final registerOptions =
          rowOptions(registers, (row) => row['name'] as String);
      var register = registerOptions.keys.first;
      var openingAmount = 0;
      final opened = await workflowForm(
        context,
        'Ouvrir une caisse pour cette vente',
        [
          Text('Vente ${document['document_number']}'),
          workflowSelect(
              'Caisse', registerOptions, (value) => register = value!,
              initial: register),
          workflowMoney('Fond de caisse', (value) => openingAmount = value,
              initial: 0),
        ],
        () async {
          await cash.openSession(
              cashRegisterId: register,
              openingAmountMinor: openingAmount,
              actor: repository.session);
        },
        submitLabel: 'Ouvrir et continuer',
        permission: 'cash.manage',
      );
      if (!opened || !context.mounted) return false;
      sessions = await repository.openSessions();
      options = _cashOptions(sessions, document['location_id']);
      if (options.isEmpty) {
        throw StateError('La session de caisse n’a pas pu être ouverte.');
      }
    }
    final total = amountInMinorUnits(document['grand_total'] as num);
    final payments = [if (total > 0) _TenderDraft(total)];
    var register = options.keys.first, change = 0;
    var due = '';
    final key = const Uuid().v4();
    final saved = await workflowForm(context, 'Encaisser et valider la vente', [
      Text(
          "Vente ${document['document_number']} · total ${formatAmount(total)}"),
      workflowSelect('Session de caisse', options, (value) => register = value!,
          initial: register),
      if (credit) ...[
        const Text('Le montant non encaissé sera inscrit au compte du client.'),
        workflowText(
            'Échéance facultative (AAAA-MM-JJ)', (value) => due = value),
      ],
      if (guestCredit)
        const Text(
            'Le crédit et son acompte sont enregistrés après confirmation de l’hôte.'),
      StatefulBuilder(
          builder: (context, update) => Column(spacing: 8, children: [
                for (final payment in payments)
                  Column(key: ObjectKey(payment), spacing: 8, children: [
                    const Divider(),
                    Row(children: [
                      Expanded(
                          child: workflowSelect(
                              'Mode de paiement',
                              paymentMethods,
                              (value) => payment.method = value!,
                              initial: payment.method,
                              changed: (value) => update(() {
                                    payment.method = value!;
                                  }))),
                      IconButton(
                          tooltip: 'Retirer ce règlement',
                          icon: const Icon(Icons.remove_circle_outline),
                          onPressed: () => update(() {
                                payments.remove(payment);
                              })),
                    ]),
                    workflowMoney(
                        'Montant appliqué', (value) => payment.amount = value,
                        initial: payment.amount, positive: true),
                    if (payment.method == 'cash')
                      workflowText('Espèces remises (facultatif)',
                          (value) => payment.received = value),
                    workflowText('Référence du paiement',
                        (value) => payment.reference = value),
                  ]),
                if (!simplified)
                  TextButton.icon(
                      onPressed: () => update(() {
                            payments.add(_TenderDraft(0));
                          }),
                      icon: const Icon(Icons.add),
                      label: const Text('Ajouter un règlement')),
              ])),
    ], () async {
      change = await repository.finalize(
          document['id'] as String,
          register,
          [
            for (final payment in payments)
              PosTender(payment.method, payment.amount,
                  cashReceived: payment.method == 'cash'
                      ? _optionalCash(payment.received)
                      : null,
                  reference: nonEmpty(payment.reference)),
          ],
          key,
          dueOn: nonEmpty(due));
    }, submitLabel: 'Valider et enregistrer');
    if (saved && context.mounted && change > 0) {
      await workflowDetails(context, 'Vente enregistrée',
          [Text('Monnaie à rendre ${formatAmount(change)}')]);
    }
    return saved;
  }

  Map<String, String> _cashOptions(List<DatabaseRow> rows, Object? location) =>
      rowOptions(
        rows.where((row) =>
            row['location_id'] == null || row['location_id'] == location),
        (row) => row['name'] as String,
      );

  int? _optionalCash(String value) {
    if (value.isEmpty) return null;
    final number = parseDecimal(value);
    if (number == null || !RegExp(r'^\d+([,.]\d{1,2})?$').hasMatch(value)) {
      throw ArgumentError('Montant d’espèces remis invalide.');
    }
    return amountInMinorUnits(number);
  }

  Future<bool> customerReturn(BuildContext context, DatabaseRow document,
      List<DatabaseRow> lines) async {
    var line = lines.first['id'] as String;
    final selected = await workflowForm(
        context,
        'Sélectionner l’article retourné',
        [
          workflowSelect(
              'Ligne de vente',
              rowOptions(
                  lines,
                  (row) =>
                      "${row['sku']} · ${row['product_name']} · ${quantityText(row['quantity'] as num)} ${row['unit']}"),
              (value) => line = value!,
              initial: line),
        ],
        () async {},
        submitLabel: 'Continuer');
    if (!selected || !context.mounted) return false;
    final (portions, sessions) = await (
      repository.portions(line),
      repository.openSessions(forReturn: true),
    ).wait;
    if (!context.mounted) return false;
    final available =
        portions.where((row) => (row['remaining'] as num) > 0).toList();
    if (available.isEmpty)
      throw StateError('Cette ligne a déjà été entièrement retournée.');
    if (simplified &&
        available
            .any((row) => row['lot_id'] != null || row['serial_id'] != null)) {
      throw StateError('Ce retour concerne un lot ou un numéro de série. '
          'Utilisez le mode avancé pour conserver sa traçabilité.');
    }
    final cash = _cashOptions(sessions, document['location_id']);
    final stockUnit = lines.firstWhere((row) => row['id'] == line)['unit'];
    var reason = '', part = '0', disposition = 'RESTOCK', method = 'cash';
    var quantity = 1.0;
    String? register;
    final key = const Uuid().v4();
    final partOptions = {
      for (var i = 0; i < available.length; i++)
        i.toString(): [
          available[i]['lot_number'],
          available[i]['serial_number'],
          'Reste ${quantityText(available[i]['remaining'] as num)} $stockUnit',
        ].whereType<String>().join(' · '),
    };
    return workflowForm(context, 'Retour client', [
      const Text('Le numéro de retour sera généré automatiquement.'),
      if (!simplified)
        workflowSelect(
            'Lot ou numéro de série', partOptions, (value) => part = value!,
            initial: part),
      workflowNumber('Quantité retournée', (value) => quantity = value,
          initial: '1', positive: true, helper: 'En $stockUnit'),
      workflowSelect(
          'État du matériel',
          const {
            'RESTOCK': 'Réintégrer au stock',
            'DAMAGED': 'Endommagé',
            'QUARANTINE': 'Mis à part'
          },
          (value) => disposition = value!,
          initial: disposition),
      workflowSelect(
          'Caisse de remboursement', cash, (value) => register = value,
          emptyLabel: 'Aucun remboursement en caisse'),
      workflowSelect(
          'Moyen de remboursement', paymentMethods, (value) => method = value!,
          initial: method),
      workflowText('Motif', (value) => reason = value, required: true),
    ], () async {
      final trace = available[int.parse(part)];
      await repository.customerReturn(
          lineId: line,
          quantity: quantity,
          disposition: disposition,
          reason: reason,
          method: method,
          key: key,
          cashSession: register,
          lotId: trace['lot_id'] as String?,
          serialId: trace['serial_id'] as String?);
    });
  }
}

class _TenderDraft {
  _TenderDraft(this.amount);
  int amount;
  String method = 'cash', received = '', reference = '';
}
