import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../core/format/qsm_money_formatter.dart';
import '../data/currency_settings.dart';
import '../data/expense_repository.dart';
import '../data/money.dart';
import '../data/supplier_returns_repository.dart';
import '../widgets/save_dialog.dart';
import '../widgets/workflow_widgets.dart';

const _statuses = {
  'PENDING': 'En attente d’approbation',
  'APPROVED': 'Approuvée',
  'REJECTED': 'Refusée',
  'PAID': 'Payée',
};

class ExpensesScreen extends StatelessWidget {
  const ExpensesScreen(
      {super.key,
      required this.repository,
      required this.cashSession,
      required this.open});
  final ExpenseRepository repository;
  final String cashSession;
  final bool open;

  @override
  Widget build(BuildContext context) => WorkflowPage<(List<DatabaseRow>, String)>(
        title: 'Dépenses de caisse',
        load: () async => (await repository.list(cashSession),
            await configuredCurrencyCode(repository.session.repository.db)),
        content: (context, data, reload) {
          final (items, currencyCode) = data;
          return workflowList([
          if (open)
            workflowAction('Déclarer une dépense', Icons.add,
                () => _submit(context, currencyCode, reload)),
        ], [
          if (items.isEmpty)
            const ListTile(title: Text('Aucune dépense pour cette session.')),
          for (final row in items)
            ListTile(
              title: Text(row['description'] as String),
              subtitle: Text([
                row['category'],
                if (row['expense_kind'] == 'personal') 'Personnel',
                _statuses[row['status']],
                row['receipt_reference'],
                row['decision_note']
              ].whereType<String>().join(' · ')),
              trailing: Wrap(
                  spacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(_money(row['amount_minor'] as int, currencyCode)),
                    if (row['status'] == 'PENDING' &&
                        repository.session.can('expenses.approve')) ...[
                      TextButton(
                          onPressed: () => _decide(context, row, true, reload),
                          child: const Text('Approuver')),
                      TextButton(
                          onPressed: () => _decide(context, row, false, reload),
                          child: const Text('Refuser')),
                    ],
                    if (row['status'] == 'APPROVED')
                      TextButton(
                          onPressed: () => _pay(context, row, currencyCode, reload),
                          child: const Text('Payer')),
                  ]),
            ),
        ]);
        },
      );

  String _money(int amount, String currencyCode) =>
      QsmMoneyFormatter.formatMinor(amount, currencyCode: currencyCode);

  Future<void> _submit(BuildContext context, String currencyCode, VoidCallback reload) async {
    var amount = 0, category = '', description = '', receipt = '';
    var personal = false;
    final key = const Uuid().v4();
    if (await workflowForm(context, 'Déclarer une dépense', [
      workflowMoney('Montant ($currencyCode)', (value) => amount = value, positive: true),
      DropdownButtonFormField<bool>(
        initialValue: false,
        decoration: const InputDecoration(labelText: 'Type de dépense'),
        items: const [
          DropdownMenuItem(value: false, child: Text('Activité')),
          DropdownMenuItem(
              value: true, child: Text('Personnel du propriétaire')),
        ],
        onChanged: (value) => personal = value ?? false,
      ),
      workflowText('Catégorie', (value) => category = value, required: true),
      workflowText('Description', (value) => description = value,
          required: true),
      workflowText('Référence du justificatif', (value) => receipt = value),
    ], () async {
      await repository.submit(cashSession, amount, category, description, key,
          receipt: nonEmpty(receipt), personal: personal);
    })) reload();
  }

  Future<void> _decide(BuildContext context, DatabaseRow row, bool approve,
      VoidCallback reload) async {
    var reason = '';
    if (await workflowForm(
        context,
        approve ? 'Approuver la dépense' : 'Refuser la dépense',
        [
          Text(row['description'] as String),
          if (!approve)
            workflowText('Motif du refus', (value) => reason = value,
                required: true),
        ],
        () => repository.decide(row['id'] as String,
            approve: approve, reason: nonEmpty(reason)),
        submitLabel: 'Confirmer')) reload();
  }

  Future<void> _pay(
      BuildContext context, DatabaseRow row, String currencyCode, VoidCallback reload) async {
    final key = const Uuid().v4();
    if (await workflowForm(context, 'Payer en espèces', [
      Text(
          "${row['description']} · ${_money(row['amount_minor'] as int, currencyCode)}"),
      const Text(
          'Le paiement sera inscrit au journal de la caisse ouverte sur ce poste.'),
    ], () async {
      await repository.pay(row['id'] as String, key);
    }, submitLabel: 'Enregistrer le paiement')) reload();
  }
}

class SupplierReturnsPanel extends StatelessWidget {
  const SupplierReturnsPanel({super.key, required this.repository});
  final SupplierReturnsRepository repository;

  @override
  Widget build(BuildContext context) =>
      WorkflowPage<(List<DatabaseRow>, List<DatabaseRow>, String)>(
        load: () async {
          final (history, eligible) =
              await (repository.history(), repository.eligible()).wait;
          return (history, eligible,
              await configuredCurrencyCode(repository.session.repository.db));
        },
        content: (context, data, reload) {
          final (returns, eligible, currencyCode) = data;
          return workflowList([
            workflowAction(
                'Nouveau retour fournisseur',
                Icons.assignment_return_outlined,
                eligible.isEmpty
                    ? null
                    : () => _post(context, eligible, reload)),
          ], [
            if (eligible.isEmpty)
              const ListTile(
                  title: Text('Aucune ligne réceptionnée à retourner.')),
            for (final row in returns)
              ListTile(
                title: Text("${row['number']} · ${row['product_name']}"),
                subtitle: Text(
                    "${row['supplier_name']} · ${row['receipt_number']} · "
                    "${quantityText(row['quantity'] as num)} ${row['unit']} · ${row['reason']}"),
                trailing: Text(QsmMoneyFormatter.formatMinor(
                    row['credit_minor'] as int, currencyCode: currencyCode)),
              ),
          ]);
        },
      );

  Future<void> _post(BuildContext context, List<DatabaseRow> lines,
      VoidCallback reload) async {
    final options = rowOptions(
        lines,
        (row) => "${row['receipt_number']} · ${row['product_name']} · "
            "${row['supplier_name']} · reste ${quantityText(row['remaining'] as num)} ${row['unit']}");
    var number = '', line = options.keys.first, reason = '';
    var count = 0.0;
    final key = const Uuid().v4();
    if (await workflowForm(context, 'Nouveau retour fournisseur', [
      workflowText('Numéro du retour', (value) => number = value,
          required: true),
      workflowSelect('Ligne de réception', options, (value) => line = value!,
          initial: line),
      workflowNumber('Quantité retournée', (value) => count = value,
          positive: true, helper: 'En unité de stock'),
      workflowText('Motif', (value) => reason = value, required: true),
    ], () async {
      await repository.post(number, line, count, reason, key);
    }, submitLabel: 'Valider le retour')) reload();
  }
}
