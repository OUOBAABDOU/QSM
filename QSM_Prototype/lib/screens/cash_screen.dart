import 'package:flutter/material.dart';

import '../data/app_database.dart';
import '../data/cash_repository.dart';
import '../data/expense_repository.dart';
import '../data/money.dart';
import '../models/commercial_document.dart';
import '../data/sales_repository.dart';
import '../models/cash_payment_input.dart';
import '../widgets/workflow_widgets.dart';
import '../widgets/session_scope.dart';
import 'expense_and_supplier_return_screens.dart';
import 'commercial_document_screen.dart';

class CashScreen extends StatelessWidget {
  const CashScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final cash = CashRepository(AppDatabase.instance.db);
    return WorkflowPage<(List<DatabaseRow>, List<DatabaseRow>)>(
      title: 'Caisse',
      writePermission: 'cash.manage',
      load: () => (cash.registers(), cash.sessions()).wait,
      content: (context, data, reload) {
        final (registers, sessions) = data;
        return workflowList([
          workflowAction(
              'Ouvrir une session',
              Icons.lock_open_outlined,
              registers.isEmpty
                  ? null
                  : () => _open(context, cash, registers, reload)),
          workflowAction('Nouvelle caisse', Icons.add_business_outlined,
              () => _register(context, cash, reload)),
        ], [
          if (sessions.isEmpty)
            const ListTile(title: Text('Aucune session de caisse.')),
          for (final session in sessions)
            ListTile(
              title: Text(session['register_name'] as String),
              subtitle: Text(
                  "${session['status'] == 'open' ? 'Ouverte' : 'Clôturée'} · "
                  "${(session['opened_at'] as String).split('T').first}"),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                await Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => _SessionScreen(
                      cash: cash, sessionId: session['id'] as String),
                ));
                reload();
              },
            ),
        ]);
      },
    );
  }

  Future<void> _register(
      BuildContext context, CashRepository cash, VoidCallback reload) async {
    var name = '';
    if (await workflowForm(context, 'Nouvelle caisse', [
      workflowText('Nom de la caisse', (value) => name = value, required: true),
    ], () async {
      await cash.createRegister(name: name);
    })) reload();
  }

  Future<void> _open(BuildContext context, CashRepository cash,
      List<DatabaseRow> registers, VoidCallback reload) async {
    final options = rowOptions(registers, (row) => row['name'] as String);
    var register = options.keys.first;
    var opening = 0;
    if (await workflowForm(context, 'Ouvrir une session', [
      workflowSelect('Caisse', options, (value) => register = value!,
          initial: register),
      workflowMoney('Fond de caisse', (value) => opening = value, initial: 0),
    ], () async {
      await cash.openSession(
          cashRegisterId: register, openingAmountMinor: opening);
    }, submitLabel: 'Ouvrir')) reload();
  }
}

typedef _SessionData = ({
  DatabaseRow session,
  List<DatabaseRow> transactions,
  int expected
});

class _SessionScreen extends StatelessWidget {
  const _SessionScreen({required this.cash, required this.sessionId});

  final CashRepository cash;
  final String sessionId;

  @override
  Widget build(BuildContext context) => WorkflowPage<_SessionData>(
        title: 'Session de caisse',
        writePermission: 'cash.manage',
        load: () async {
          final (sessions, transactions, expected) = await (
            cash.sessions(),
            cash.transactions(sessionId),
            cash.expectedCashBalance(sessionId),
          ).wait;
          return (
            session:
                sessions.firstWhere((session) => session['id'] == sessionId),
            transactions: transactions,
            expected: expected
          );
        },
        content: (context, data, reload) {
          final session = data.session;
          final actor = SessionScope.of(context);
          final open = session['status'] == 'open';
          final register = session['cash_register_id'] as String;
          return workflowList([
            if (actor != null)
              workflowAction('Dépenses', Icons.receipt_long_outlined, () async {
                await Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => ExpensesScreen(
                        repository: ExpenseRepository(actor),
                        cashSession: sessionId,
                        open: open)));
                reload();
              }),
            if (open) ...[
              workflowAction('Encaisser', Icons.payments_outlined,
                  () => _payment(context, register, reload)),
              workflowAction('Entrée d’espèces', Icons.add,
                  () => _movement(context, register, 'cash_in', reload)),
              workflowAction('Sortie d’espèces', Icons.remove,
                  () => _movement(context, register, 'cash_out', reload)),
              workflowAction('Clôturer', Icons.lock_outline,
                  () => _close(context, data.expected, reload)),
            ],
          ], [
            Text(session['register_name'] as String,
                style: Theme.of(context).textTheme.titleLarge),
            ListTile(
                title:
                    Text('Espèces théoriques  ${formatAmount(data.expected)}'),
                subtitle: Text(
                    'Fond initial  ${formatAmount(session['opening_amount_minor'] as int)}')),
            if (session['counted_amount_minor'] case final int counted)
              ListTile(
                  title: Text('Espèces comptées  ${formatAmount(counted)}'),
                  subtitle:
                      Text('Écart  ${formatAmount(counted - data.expected)}')),
            const Divider(),
            if (data.transactions.isEmpty)
              const ListTile(title: Text('Aucun mouvement.')),
            for (final row in data.transactions)
              ListTile(
                title: Text(_label(row['transaction_type'])),
                subtitle: Text([
                  paymentMethods[row['payment_method']],
                  row['sale_number'],
                  row['customer_name'],
                  row['reference'],
                  row['note'],
                  if (actor?.can('documents.issue') == true &&
                      row['transaction_type'] == 'payment')
                    'Ouvrir le reçu PDF',
                ].whereType<String>().join(' · ')),
                trailing: Text(formatAmount(row['amount_minor'] as int)),
                onTap: actor != null &&
                        actor.can('documents.issue') &&
                        row['transaction_type'] == 'payment'
                    ? () => openCommercialDocument(context, actor,
                        CommercialDocumentKind.receipt, row['id'] as String)
                    : null,
              ),
          ]);
        },
      );

  String _label(Object? type) => switch (type) {
        'cash_in' => 'Entrée d’espèces',
        'cash_out' => 'Sortie d’espèces',
        'refund' => 'Remboursement',
        _ => 'Encaissement',
      };

  Future<void> _payment(
      BuildContext context, String register, VoidCallback reload) async {
    try {
      final (sales, customers) = await (
        cash.receivableSales(),
        SalesRepository(cash.db).searchCustomers(''),
      ).wait;
      if (!context.mounted) return;
      final saleOptions = rowOptions(
          sales,
          (row) =>
              "${row['document_number']} · reste ${formatAmount(row['remaining_minor'] as int)}");
      final customerOptions =
          rowOptions(customers, (row) => row['name'] as String);
      String? sale, customer;
      var method = 'cash', note = '', reference = '';
      var amount = 0;
      if (await workflowForm(context, 'Encaisser', [
        workflowSelect('Vente à régler', saleOptions, (value) => sale = value,
            emptyLabel: 'Paiement libre'),
        workflowSelect('Client pour un paiement libre', customerOptions,
            (value) => customer = value,
            emptyLabel: 'Aucun client'),
        workflowMoney('Montant encaissé', (value) => amount = value,
            positive: true),
        workflowSelect(
            'Mode de paiement', paymentMethods, (value) => method = value!,
            initial: method),
        workflowText('Référence', (value) => reference = value),
        workflowText('Note', (value) => note = value),
      ], () async {
        await cash.recordPayment(CashPaymentInput(
          cashRegisterId: register,
          sessionId: sessionId,
          amountMinor: amount,
          paymentMethod: method,
          saleId: sale,
          customerId: sale == null ? customer : null,
          note: nonEmpty(note),
          reference: nonEmpty(reference),
        ));
      })) reload();
    } catch (error) {
      workflowError(context, error);
    }
  }

  Future<void> _movement(BuildContext context, String register, String type,
      VoidCallback reload) async {
    var amount = 0, note = '';
    if (await workflowForm(context, _label(type), [
      workflowMoney('Montant', (value) => amount = value, positive: true),
      workflowText('Motif', (value) => note = value),
    ], () async {
      await cash.recordCashMovement(
          cashRegisterId: register,
          sessionId: sessionId,
          type: type,
          amountMinor: amount,
          note: nonEmpty(note));
    })) reload();
  }

  Future<void> _close(
      BuildContext context, int expected, VoidCallback reload) async {
    var counted = 0;
    if (await workflowForm(
        context,
        'Clôturer la session',
        [
          Text('Solde théorique en espèces  ${formatAmount(expected)}'),
          workflowMoney('Montant compté', (value) => counted = value),
        ],
        () => cash.closeSession(
            sessionId: sessionId, countedAmountMinor: counted),
        submitLabel: 'Clôturer')) reload();
  }
}
