import 'package:flutter/material.dart';

import '../data/app_database.dart';
import '../data/money.dart';
import '../data/pos_repository.dart';
import '../data/sales_repository.dart';
import '../data/stock_repository.dart';
import '../models/sale_line_input.dart';
import '../widgets/save_dialog.dart';
import '../widgets/session_scope.dart';
import '../widgets/workflow_widgets.dart';
import 'pos_dialogs.dart';

const _channels = {'RETAIL': 'Détail', 'WHOLESALE': 'Gros'};
const _paymentModes = {'CASH': 'Comptant', 'CREDIT': 'Crédit'};
const _customerTypes = {'INDIVIDUAL': 'Particulier', 'COMPANY': 'Entreprise'};

typedef _SalesView = ({
  List<DatabaseRow> documents,
  Map<String, String> customers,
  Map<String, String> products,
  Map<String, String> locations,
});

class SalesScreen extends StatelessWidget {
  const SalesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final sales = SalesRepository(AppDatabase.instance.db);
    final stock = StockRepository();
    return WorkflowPage<_SalesView>(
      title: 'Ventes, devis et point de vente',
      writePermission: 'sales.create',
      load: () async {
        final (documents, customers, products, locations) = await (
          sales.listDocuments(),
          sales.searchCustomers(''),
          stock.products(),
          stock.locations(),
        ).wait;
        return (
          documents: documents,
          customers: rowOptions(
              customers, (row) => "${row['customer_code']} · ${row['name']}"),
          products:
              rowOptions(products, (row) => "${row['sku']} · ${row['name']}"),
          locations: rowOptions(locations, (row) => row['name'] as String),
        );
      },
      content: (context, data, reload) => workflowList(
        [
          workflowAction('Nouveau client', Icons.person_add_outlined,
              () => _newCustomer(context, sales, reload)),
          workflowAction(
              'Nouveau devis',
              Icons.request_quote_outlined,
              data.products.isEmpty
                  ? null
                  : () => _newDocument(context, sales, data, reload,
                      isSale: false)),
          workflowAction(
              'Nouvelle vente',
              Icons.point_of_sale,
              data.products.isEmpty || data.locations.isEmpty
                  ? null
                  : () =>
                      _newDocument(context, sales, data, reload, isSale: true)),
        ],
        [
          if (data.products.isEmpty)
            const Text(
                'Ajoutez un produit au catalogue pour créer un document.'),
          if (data.documents.isEmpty)
            const ListTile(title: Text('Aucun devis ni vente.')),
          for (final doc in data.documents)
            ListTile(
              title: Text(doc['document_number'] as String),
              subtitle: Text([
                doc['document_type'] == 'SALE' ? 'Vente' : 'Devis',
                _status(doc['status']),
                doc['customer_name'] ?? 'Client de passage',
                doc['location_name'],
              ].whereType<String>().join(' · ')),
              trailing: Text(
                  formatAmount(amountInMinorUnits(doc['grand_total'] as num))),
              onTap: () => _openDocument(context, sales, doc, data, reload),
            ),
          const Divider(),
          Text('Clients', style: Theme.of(context).textTheme.titleMedium),
          if (data.customers.isEmpty)
            const ListTile(title: Text('Aucun client enregistré.')),
          for (final customer in data.customers.values)
            ListTile(title: Text(customer)),
        ],
      ),
    );
  }

  String _status(Object? status) => switch (status) {
        'DRAFT' => 'Brouillon',
        'VALIDATED' => 'Validée',
        'CONVERTED' => 'Converti',
        'CANCELLED' => 'Annulé',
        _ => status.toString(),
      };

  Future<void> _newCustomer(
      BuildContext context, SalesRepository sales, VoidCallback reload) async {
    var code = '', name = '', phone = '', email = '', type = 'INDIVIDUAL';
    var credit = 0.0;
    final saved = await workflowForm(context, 'Nouveau client', [
      workflowText('Code client', (value) => code = value, required: true),
      workflowText('Nom du client', (value) => name = value, required: true),
      workflowSelect('Type de client', _customerTypes, (value) => type = value!,
          initial: type),
      workflowText('Téléphone', (value) => phone = value),
      workflowText('Adresse e-mail', (value) => email = value),
      workflowNumber('Plafond de crédit indicatif', (value) => credit = value,
          initial: '0'),
    ], () async {
      await sales.createCustomer(
          code: code,
          name: name,
          type: type,
          phone: nonEmpty(phone),
          email: nonEmpty(email),
          creditLimit: credit);
    }, permission: 'customers.manage');
    if (saved) reload();
  }

  Future<void> _newDocument(BuildContext context, SalesRepository sales,
      _SalesView data, VoidCallback reload,
      {required bool isSale}) async {
    var number = '', notes = '';
    String? customer;
    final sale = _SaleSettings(data.locations);
    final lines = [
      _SaleLine(data.products.length == 1 ? data.products.keys.single : null)
    ];
    final saved = await workflowForm(
        context, isSale ? 'Nouvelle vente' : 'Nouveau devis', [
      workflowText('Numéro du document', (value) => number = value,
          required: true),
      workflowSelect('Client', data.customers, (value) => customer = value,
          emptyLabel: 'Client de passage'),
      if (isSale) ...sale.fields,
      StatefulBuilder(
          builder: (context, setLines) => Column(
                children: [
                  for (final line in lines)
                    Column(
                      key: ObjectKey(line),
                      spacing: 8,
                      children: [
                        const Divider(),
                        Row(children: [
                          Expanded(
                              child: workflowSelect('Produit', data.products,
                                  (value) => line.product = value,
                                  initial: line.product,
                                  changed: (value) => line.product = value)),
                          if (lines.length > 1)
                            IconButton(
                              tooltip: 'Retirer cette ligne',
                              onPressed: () => setLines(() {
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
                        ]),
                        Row(spacing: 8, children: [
                          Expanded(
                              child: workflowNumber('Remise (%)',
                                  (value) => line.discount = value,
                                  initial: '0', maximum: 100)),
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
                        onPressed: () => setLines(() {
                          lines.add(_SaleLine(null));
                        }),
                        icon: const Icon(Icons.add),
                        label: const Text('Ajouter une ligne'),
                      )),
                ],
              )),
      workflowText('Notes', (value) => notes = value),
    ], () async {
      await sales.createDocument(
        number: number,
        type: isSale ? 'SALE' : 'QUOTE',
        customerId: customer,
        locationId: isSale ? sale.location : null,
        channel: isSale ? sale.channel : null,
        paymentMode: isSale ? sale.mode : null,
        notes: nonEmpty(notes),
        lines: [
          for (final line in lines)
            SaleLineInput(
                productId: line.product!,
                quantity: line.quantity,
                unitPrice: line.price,
                discountRate: line.discount,
                taxRate: line.tax),
        ],
      );
    });
    if (saved) reload();
  }

  Future<void> _openDocument(BuildContext context, SalesRepository sales,
      DatabaseRow doc, _SalesView data, VoidCallback reload) async {
    try {
      final id = doc['id'] as String;
      final session = SessionScope.of(context);
      final lines = await sales.documentLines(id);
      final pos = session == null ? null : PosRepository(session);
      final returns = pos == null || doc['status'] != 'VALIDATED'
          ? <DatabaseRow>[]
          : await pos.returns(id);
      if (!context.mounted) return;
      final isSale = doc['document_type'] == 'SALE';
      final canAct = doc['status'] == 'DRAFT' &&
          (session?.can('sales.create') ?? true) &&
          (isSale || data.locations.isNotEmpty);
      final canReturn = isSale &&
          doc['status'] == 'VALIDATED' &&
          lines.isNotEmpty &&
          (session?.can('sales.return') ?? false);
      final act = await showDialog<String>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(doc['document_number'] as String),
          content: SizedBox(
              width: 560,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text([
                      _status(doc['status']),
                      doc['customer_name'],
                      doc['location_name'],
                      _channels[doc['sale_channel']],
                      _paymentModes[doc['payment_mode']]
                    ].whereType<String>().join(' · ')),
                    for (final line in lines)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(line['product_name'] as String),
                        subtitle: Text(
                            "${quantityText(line['quantity'] as num)} ${line['unit']}"),
                        trailing: Text(formatAmount(
                            amountInMinorUnits(line['line_total'] as num))),
                      ),
                    Text(
                        "Total ${formatAmount(amountInMinorUnits(doc['grand_total'] as num))}"),
                    for (final item in returns)
                      ListTile(
                        title: Text(
                            "Retour ${item['number']} · ${item['product_name']}"),
                        trailing:
                            Text(formatAmount(item['credit_minor'] as int)),
                      ),
                  ],
                ),
              )),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: const Text('Fermer')),
            if (canAct)
              FilledButton(
                  onPressed: () => Navigator.pop(dialog, 'VALIDATE'),
                  child:
                      Text(isSale ? 'Valider la vente' : 'Convertir en vente')),
            if (canReturn)
              FilledButton.tonal(
                  onPressed: () => Navigator.pop(dialog, 'RETURN'),
                  child: const Text('Retour client')),
          ],
        ),
      );
      if (act == null || !context.mounted) return;
      if (act == 'RETURN' && pos != null) {
        if (await PosDialogs(pos).customerReturn(context, doc, lines)) reload();
        return;
      }
      if (isSale) {
        if (pos != null) {
          if (await PosDialogs(pos).checkout(context, doc)) reload();
          return;
        }
        if (await workflowForm(
            context,
            'Valider la vente',
            [
              const Text(
                  'La validation enregistre la sortie de stock. Le règlement se fait dans Caisse.'),
            ],
            () => sales.validateSale(id),
            submitLabel: 'Valider')) reload();
        return;
      }
      var number = '';
      final sale = _SaleSettings(data.locations);
      if (await workflowForm(context, 'Convertir en vente', [
        workflowText('Numéro de vente', (value) => number = value,
            required: true),
        ...sale.fields,
      ], () async {
        await sales.convertQuoteToSale(
            quoteId: id,
            saleNumber: number,
            locationId: sale.location!,
            channel: sale.channel,
            paymentMode: sale.mode);
      }, submitLabel: 'Convertir')) reload();
    } catch (error) {
      workflowError(context, error);
    }
  }
}

class _SaleSettings {
  _SaleSettings(this.locations);

  final Map<String, String> locations;
  String? location;
  String channel = 'RETAIL', mode = 'CASH';

  List<Widget> get fields => [
        workflowSelect(
            'Emplacement de vente', locations, (value) => location = value,
            initial: locations.keys.firstOrNull),
        workflowSelect('Canal de vente', _channels, (value) => channel = value!,
            initial: channel),
        workflowSelect('Mode de vente', _paymentModes, (value) => mode = value!,
            initial: mode),
      ];
}

class _SaleLine {
  _SaleLine(this.product);

  String? product;
  double quantity = 1, price = 0, discount = 0, tax = 0;
}
