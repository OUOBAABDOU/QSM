import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../core/format/qsm_money_formatter.dart';
import '../data/app_database.dart';
import '../data/cash_repository.dart';
import '../data/currency_settings.dart';
import '../data/expense_repository.dart';
import '../data/mobile_store_scope.dart';
import '../data/money.dart';
import '../data/store_offline_stock.dart';
import '../data/store_sync_repository.dart';
import '../models/commercial_document.dart';
import '../data/sales_repository.dart';
import '../models/cash_payment_input.dart';
import '../widgets/workflow_widgets.dart';
import '../widgets/session_scope.dart';
import '../widgets/store_sync_panel.dart';
import 'expense_and_supplier_return_screens.dart';
import 'commercial_document_screen.dart';

class CashScreen extends StatelessWidget {
  const CashScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final cash = CashRepository(AppDatabase.instance.db);
    final actor = SessionScope.of(context);
    final sync =
        actor == null ? null : StoreSyncRepository(actor, forCash: true);
    return WorkflowPage<
        (List<DatabaseRow>, List<DatabaseRow>, StoreSyncStatus?, String)>(
      title: 'Caisse',
      writePermission: 'cash.manage',
      refresh: sync == null ? null : StoreSyncRepository.updates,
      load: () async {
        final (registers, sessions) =
            await (cash.registers(), cash.sessions()).wait;
        return (registers, sessions, await sync?.status(),
            await configuredCurrencyCode(AppDatabase.instance.db));
      },
      content: (context, data, reload) {
        final (registers, sessions, status, currencyCode) = data;
        return workflowList([
          workflowAction(
              'Ouvrir une session',
              Icons.lock_open_outlined,
              registers.isEmpty
                  ? null
                  : () => _open(context, cash, registers, currencyCode, reload)),
          workflowAction('Nouvelle caisse', Icons.add_business_outlined,
              () => _register(context, cash, reload)),
        ], [
          if (status != null) ...[
            StoreSyncPanel(status: status, repository: sync!, reload: reload),
            const SizedBox(height: 16),
            Text('Sessions de cet appareil',
                style: Theme.of(context).textTheme.titleMedium),
          ],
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
          if (status != null && status.payments.isNotEmpty) ...[
            const Divider(),
            Text('Derniers encaissements partagés',
                style: Theme.of(context).textTheme.titleMedium),
            for (final payment in status.payments)
              StoreSharedPayment(payment, currencyCode: currencyCode),
          ],
          if (status?.ready == true &&
              status!.link?.role != 'STOCK_KEEPER') ...[
            const Divider(),
            Text('Quantités vendables par caisse',
                style: Theme.of(context).textTheme.titleMedium),
            if (status.quotas.isEmpty)
              const ListTile(
                  subtitle: Text(
                      'Demande une attribution au responsable, puis synchronise cette caisse.')),
            for (final quota in status.quotas)
              ListTile(
                title: Text("${quota['sku']} · ${quota['name']}"),
                subtitle: Text(
                    "${quota['register_name']} · ${quota['location_name']}"),
                trailing: Text(quota['valid'] == 1
                    ? "${StoreOfflineStock.quantityText(quota['remaining'] as int)} ${quota['unit']}"
                    : 'À valider'),
              ),
          ],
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
      await cash.createRegister(name: name, actor: SessionScope.of(context));
    })) reload();
  }

  Future<void> _open(BuildContext context, CashRepository cash,
      List<DatabaseRow> registers, String currencyCode,
      VoidCallback reload) async {
    final options = rowOptions(registers, (row) => row['name'] as String);
    var register = options.keys.first;
    var opening = 0;
    if (await workflowForm(context, 'Ouvrir une session', [
      Text('Montants en $currencyCode'),
      workflowSelect('Caisse', options, (value) => register = value!,
          initial: register),
      workflowMoney('Fond de caisse', (value) => opening = value,
          initial: 0),
    ], () async {
      await cash.openSession(
          cashRegisterId: register,
          openingAmountMinor: opening,
          actor: SessionScope.of(context));
    }, submitLabel: 'Ouvrir')) reload();
  }
}

typedef _SessionData = ({
  DatabaseRow session,
  List<DatabaseRow> transactions,
  List<DatabaseRow> creditSubmissions,
  int expected,
  String currencyCode
});

class _SessionScreen extends StatelessWidget {
  const _SessionScreen({required this.cash, required this.sessionId});

  final CashRepository cash;
  final String sessionId;

  @override
  Widget build(BuildContext context) => WorkflowPage<_SessionData>(
        title: 'Session de caisse',
        writePermission: 'cash.manage',
        refresh: StoreSyncRepository.updates,
        load: () async {
          final (sessions, transactions, submissions, expected, currencyCode) = await (
            cash.sessions(),
            cash.transactions(sessionId),
            cash.creditSubmissions(sessionId),
            cash.expectedCashBalance(sessionId),
            configuredCurrencyCode(AppDatabase.instance.db),
          ).wait;
          return (
            session:
                sessions.firstWhere((session) => session['id'] == sessionId),
            transactions: transactions,
            creditSubmissions: submissions,
            expected: expected,
            currencyCode: currencyCode,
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
                  () => _close(context, data.expected, data.currencyCode, reload)),
            ],
          ], [
            Text(session['register_name'] as String,
                style: Theme.of(context).textTheme.titleLarge),
            ListTile(
                title:
                    Text('Espèces théoriques  ${_money(data.expected, data.currencyCode)}'),
                subtitle: Text(
                    'Fond initial  ${_money(session['opening_amount_minor'] as int, data.currencyCode)}')),
            if (session['counted_amount_minor'] case final int counted)
              ListTile(
                  title: Text('Espèces comptées  ${_money(counted, data.currencyCode)}'),
                  subtitle:
                      Text('Écart  ${_money(counted - data.expected, data.currencyCode)}')),
            const Divider(),
            for (final item in data.creditSubmissions)
              ListTile(
                leading: Icon(item['state'] == 'REVIEW'
                    ? Icons.warning_amber_outlined
                    : Icons.sync),
                title: Text("Crédit · ${item['reference']}"),
                subtitle: Text(switch (item['state']) {
                  'REVIEW' => "À vérifier · ${item['review_reason']}",
                  'SYNCED' => 'Confirmé par l’hôte · inscription en caisse en cours',
                  _ => 'En attente de confirmation',
                }),
              ),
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
                trailing: Text(_money(row['amount_minor'] as int, data.currencyCode)),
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

  String _money(int amount, String currencyCode) =>
      QsmMoneyFormatter.formatMinor(amount, currencyCode: currencyCode);

  Future<void> _payment(
      BuildContext context, String register, VoidCallback reload) async {
    final actor = SessionScope.of(context);
    try {
      final (sales, customers, scope) = await (
        cash.receivableSales(),
        SalesRepository(cash.db).searchCustomers(''),
        MobileStoreScope.of(cash.db),
      ).wait;
      final currencyCode = await configuredCurrencyCode(cash.db);
      if (!context.mounted) return;
      final saleOptions = rowOptions(sales, (row) {
        if (row['shared_credit'] != 1) {
          return "${row['document_number']} · reste ${QsmMoneyFormatter.formatMinor(row['remaining_minor'] as int, currencyCode: currencyCode)}";
        }
        return [
            row['document_number'] as String,
            if (row['customer_name'] case final String name) name,
            'Reste ${QsmMoneyFormatter.formatMinor(row['remaining_minor'] as int, currencyCode: currencyCode)}',
            if (row['due_on'] case final String due) 'Échéance $due',
        ].join(' · ');
      });
      final customerOptions =
          rowOptions(customers, (row) => row['name'] as String);
      String? sale, customer;
      var method = 'cash', note = '', reference = '';
      var amount = 0;
      final key = const Uuid().v4();
      if (await workflowForm(context, 'Encaisser', [
        workflowSelect('Vente à régler', saleOptions, (value) => sale = value,
            emptyLabel: 'Paiement libre'),
        if (scope == MobileStoreScope.guest &&
            sales.any((row) => row['shared_credit'] == 1))
          const Text('Un règlement de crédit partagé apparaît en caisse après confirmation de l’hôte.'),
        workflowSelect('Client pour un paiement libre', customerOptions,
            (value) => customer = value,
            emptyLabel: 'Aucun client'),
        workflowMoney('Montant encaissé ($currencyCode)', (value) => amount = value,
            positive: true),
        workflowSelect(
            'Mode de paiement', paymentMethods, (value) => method = value!,
            initial: method),
        workflowText('Référence', (value) => reference = value),
        workflowText('Note', (value) => note = value),
      ], () async {
        await cash.recordPayment(
            CashPaymentInput(
              cashRegisterId: register,
              sessionId: sessionId,
              amountMinor: amount,
              paymentMethod: method,
              saleId: sale,
              customerId: sale == null ? customer : null,
              note: nonEmpty(note),
              reference: nonEmpty(reference),
            ),
            actor: actor,
            operationKey: key);
      })) reload();
    } catch (error) {
      workflowError(context, error);
    }
  }

  Future<void> _movement(BuildContext context, String register, String type,
      VoidCallback reload) async {
    var amount = 0, note = '';
    final currencyCode = await configuredCurrencyCode(cash.db);
    if (await workflowForm(context, _label(type), [
      workflowMoney('Montant ($currencyCode)', (value) => amount = value,
          positive: true),
      workflowText('Motif', (value) => note = value),
    ], () async {
      await cash.recordCashMovement(
          cashRegisterId: register,
          sessionId: sessionId,
          type: type,
          amountMinor: amount,
          note: nonEmpty(note),
          actor: SessionScope.of(context));
    })) reload();
  }

  Future<void> _close(BuildContext context, int expected, String currencyCode,
      VoidCallback reload) async {
    var counted = 0;
    if (await workflowForm(
        context,
        'Clôturer la session',
        [
          Text('Solde théorique en espèces  ${QsmMoneyFormatter.formatMinor(expected, currencyCode: currencyCode)}'),
          workflowMoney('Montant compté ($currencyCode)', (value) => counted = value),
        ],
        () => cash.closeSession(
            sessionId: sessionId,
            countedAmountMinor: counted,
            actor: SessionScope.of(context)),
        submitLabel: 'Clôturer')) reload();
  }
}
