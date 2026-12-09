import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../data/app_database.dart';
import '../data/money.dart';
import '../data/purchase_repository.dart';
import '../data/supplier_billing_repository.dart';
import '../models/supplier_invoice_line_input.dart';
import '../widgets/save_dialog.dart';
import '../widgets/session_scope.dart';
import '../widgets/workflow_widgets.dart';

typedef _BillingData = ({
  List<DatabaseRow> invoices,
  List<DatabaseRow> balances,
  List<DatabaseRow> suppliers,
  List<DatabaseRow> orders,
});

class SupplierBillingPanel extends StatelessWidget {
  const SupplierBillingPanel({super.key});

  @override
  Widget build(BuildContext context) {
    final db = AppDatabase.instance.db;
    final billing = SupplierBillingRepository(db);
    final purchases = PurchaseRepository(db);
    return WorkflowPage<_BillingData>(
      writePermission: 'purchases.manage',
      load: () async {
        final (invoices, balances, suppliers, orders) = await (
          billing.invoices(),
          billing.supplierBalances(),
          purchases.suppliers(),
          purchases.purchaseOrders(),
        ).wait;
        return (
          invoices: invoices,
          balances: balances,
          suppliers: suppliers,
          orders: orders
        );
      },
      content: (context, data, reload) => workflowList([
        workflowAction(
            'Nouvelle facture',
            Icons.receipt_long_outlined,
            data.suppliers.isEmpty
                ? null
                : () => _create(context, billing, data, reload)),
      ], [
        if (data.suppliers.isEmpty)
          const Text('Ajoutez un fournisseur avant de saisir une facture.'),
        if (data.invoices.isEmpty)
          const ListTile(title: Text('Aucune facture fournisseur.')),
        for (final row in data.invoices)
          ListTile(
            title: Text("${row['invoice_number']} · ${row['supplier_name']}"),
            subtitle: Text(
                "${_status(row['status'])} · reste ${formatAmount(row['remaining_minor'] as int)}"),
            onTap: () => _details(context, billing, row),
            trailing: (row['remaining_minor'] as int) > 0 &&
                    row['status'] != 'CANCELLED'
                ? TextButton(
                    onPressed: () => _pay(context, billing, row, reload),
                    child: const Text('Régler'))
                : null,
          ),
        if (data.balances.isNotEmpty) ...[
          const Divider(),
          Text('Soldes fournisseurs',
              style: Theme.of(context).textTheme.titleMedium),
          for (final row in data.balances)
            ListTile(
                title: Text(row['name'] as String),
                trailing: Text(formatAmount(row['balance_minor'] as int))),
        ],
      ]),
    );
  }

  String _status(Object? status) => switch (status) {
        'VALIDATED' => 'Validée',
        'PARTIALLY_PAID' => 'Règlement partiel',
        'PAID' => 'Réglée',
        'CANCELLED' => 'Annulée',
        _ => status.toString(),
      };

  Future<void> _create(BuildContext context, SupplierBillingRepository billing,
      _BillingData data, VoidCallback reload) async {
    final suppliers =
        rowOptions(data.suppliers, (row) => "${row['code']} · ${row['name']}");
    final orders = rowOptions(
        data.orders.where((row) => row['status'] != 'CANCELLED'),
        (row) => "${row['order_number']} · ${row['supplier_name']}");
    var supplier = suppliers.keys.first, number = '', due = '', notes = '';
    var date = DateTime.now().toIso8601String().split('T').first;
    String? order;
    final lines = [_InvoiceDraft()];
    if (await workflowForm(context, 'Nouvelle facture fournisseur', [
      workflowText('Numéro de facture', (value) => number = value,
          required: true),
      workflowSelect('Fournisseur', suppliers, (value) => supplier = value!,
          initial: supplier),
      workflowSelect('Commande liée', orders, (value) => order = value,
          emptyLabel: 'Aucune commande'),
      workflowText('Date de facture (AAAA-MM-JJ)', (value) => date = value,
          required: true, initial: date),
      workflowText('Échéance (AAAA-MM-JJ)', (value) => due = value),
      StatefulBuilder(
          builder: (context, update) => Column(
                children: [
                  for (final line in lines)
                    Column(
                      key: ObjectKey(line),
                      spacing: 8,
                      children: [
                        const Divider(),
                        Row(children: [
                          Expanded(
                              child: workflowText('Désignation facturée',
                                  (value) => line.description = value,
                                  required: true)),
                          if (lines.length > 1)
                            IconButton(
                              tooltip: 'Retirer cette ligne',
                              onPressed: () => update(() {
                                lines.remove(line);
                              }),
                              icon: const Icon(Icons.remove_circle_outline),
                            ),
                        ]),
                        Row(spacing: 8, children: [
                          Expanded(
                              child: workflowNumber(
                                  'Quantité', (value) => line.quantity = value,
                                  initial: '1', positive: true)),
                          Expanded(
                              child: workflowNumber('Prix unitaire',
                                  (value) => line.price = value)),
                          Expanded(
                              child: workflowNumber(
                                  'Taxe (%)', (value) => line.tax = value,
                                  initial: '0', maximum: 100)),
                        ]),
                      ],
                    ),
                  Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () => update(() {
                          lines.add(_InvoiceDraft());
                        }),
                        icon: const Icon(Icons.add),
                        label: const Text('Ajouter une ligne'),
                      )),
                ],
              )),
      workflowText('Notes', (value) => notes = value),
    ], () async {
      await billing.createInvoice(
          invoiceNumber: number,
          supplierId: supplier,
          purchaseOrderId: order,
          invoiceDate: date,
          dueDate: nonEmpty(due),
          notes: nonEmpty(notes),
          lines: [
            for (final line in lines)
              SupplierInvoiceLineInput(
                  description: line.description,
                  quantity: line.quantity,
                  unitPrice: line.price,
                  taxRate: line.tax),
          ]);
    }, submitLabel: 'Valider la facture')) reload();
  }

  Future<void> _details(BuildContext context, SupplierBillingRepository billing,
      DatabaseRow row) async {
    try {
      final id = row['id'] as String;
      final (lines, payments) =
          await (billing.lines(id), billing.payments(id)).wait;
      if (!context.mounted) return;
      await workflowDetails(context, row['invoice_number'] as String, [
        Text("${row['supplier_name']} · ${_status(row['status'])}"),
        if (row['order_number'] case final String number)
          Text('Commande $number'),
        Text(
            "Total ${formatAmount(row['total_minor'] as int)} · reste ${formatAmount(row['remaining_minor'] as int)}"),
        if (row['due_date'] case final String due) Text('Échéance $due'),
        for (final line in lines)
          ListTile(
            title: Text(line['description'] as String),
            subtitle: Text(
                "${quantityText(line['quantity'] as num)} · taxe ${quantityText(line['tax_rate'] as num)} %"),
            trailing: Text(formatAmount(
                (line['subtotal_minor'] as int) + (line['tax_minor'] as int))),
          ),
        if (payments.isNotEmpty) ...[
          const Divider(),
          Text('Règlements', style: Theme.of(context).textTheme.titleMedium),
          for (final payment in payments)
            ListTile(
              title: Text(formatAmount(payment['amount_minor'] as int)),
              subtitle: Text([
                paymentMethods[payment['payment_method']],
                payment['reference'],
                payment['paid_at'].toString().split('T').first
              ].whereType<String>().join(' · ')),
            ),
        ],
      ]);
    } catch (error) {
      workflowError(context, error);
    }
  }

  Future<void> _pay(BuildContext context, SupplierBillingRepository billing,
      DatabaseRow row, VoidCallback reload) async {
    final actor = SessionScope.of(context);
    final key = const Uuid().v4();
    var amount = 0;
    var method = 'cash', reference = '', notes = '';
    if (await workflowForm(
        context,
        'Régler la facture',
        [
          Text(
              "Reste à régler  ${formatAmount(row['remaining_minor'] as int)}"),
          workflowMoney('Montant du règlement', (value) => amount = value,
              positive: true),
          workflowSelect(
              'Mode de paiement', paymentMethods, (value) => method = value!,
              initial: method),
          workflowText('Référence', (value) => reference = value),
          workflowText('Note', (value) => notes = value),
        ],
        () => billing.recordPayment(
            invoiceId: row['id'] as String,
            amountMinor: amount,
            paymentMethod: method,
            reference: nonEmpty(reference),
            actor: actor,
            operationKey: key,
            notes: nonEmpty(notes)))) reload();
  }
}

class _InvoiceDraft {
  String description = '';
  double quantity = 1, price = 0, tax = 0;
}
