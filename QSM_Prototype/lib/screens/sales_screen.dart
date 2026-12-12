import 'package:flutter/material.dart';

import '../data/app_database.dart';
import '../data/money.dart';
import '../data/pos_repository.dart';
import '../data/product_repository.dart';
import '../data/product_units_repository.dart';
import '../data/sales_repository.dart';
import '../models/commercial_document.dart';
import '../models/product.dart';
import '../models/product_unit.dart';
import '../data/stock_repository.dart';
import '../data/store_sync_repository.dart';
import '../models/sale_line_input.dart';
import '../models/sale_tariff.dart';
import '../widgets/barcode_scan_button.dart';
import '../widgets/product_unit_picker.dart';
import '../widgets/save_dialog.dart';
import '../widgets/session_scope.dart';
import '../widgets/workflow_widgets.dart';
import 'commercial_document_screen.dart';
import 'pos_dialogs.dart';

const _channels = {'RETAIL': 'Détail', 'WHOLESALE': 'Gros'};
const _paymentModes = {'CASH': 'Comptant', 'CREDIT': 'Crédit'};
const _customerTypes = {'INDIVIDUAL': 'Particulier', 'COMPANY': 'Entreprise'};

typedef _SalesView = ({
  List<DatabaseRow> documents,
  Map<String, String> customers,
  Map<String, Product> products,
  Map<String, List<ProductUnit>> conversions,
  Map<String, SharedProductCode> sharedCodes,
  Map<String, String> locations,
});

class SalesScreen extends StatelessWidget {
  const SalesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final sales = SalesRepository(AppDatabase.instance.db);
    final stock = StockRepository();
    final catalog = ProductRepository(executor: sales.db);
    return WorkflowPage<_SalesView>(
      title: 'Ventes, devis et point de vente',
      writePermission: 'sales.create',
      refresh: StoreSyncRepository.updates,
      load: () async {
        final (
          documents,
          customers,
          products,
          locations,
          conversions,
          sharedCodes
        ) = await (
          sales.listDocuments(),
          sales.searchCustomers(''),
          catalog.list(),
          stock.locations(),
          ProductUnitsRepository(AppDatabase.instance.db).byProduct(),
          catalog.sharedCodes(),
        ).wait;
        return (
          documents: documents,
          customers: rowOptions(
              customers, (row) => "${row['customer_code']} · ${row['name']}"),
          products: {for (final product in products) product.id: product},
          conversions: conversions,
          sharedCodes: sharedCodes,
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
                _documentStatus(doc),
                if (doc['stock_reserved'] == 1) 'Stock réservé',
                SaleTariff.fromCode(doc['pricing_tier'])?.label,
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

  String _documentStatus(DatabaseRow doc) => switch (doc['credit_state']) {
        'PENDING' => 'Crédit en attente',
        'SYNCED' => 'Crédit confirmé par l’hôte',
        'REVIEW' => 'Crédit à vérifier',
        _ => _status(doc['status']),
      };

  Future<void> _newCustomer(
      BuildContext context, SalesRepository sales, VoidCallback reload) async {
    var code = '', name = '', phone = '', email = '', type = 'INDIVIDUAL';
    var credit = 0;
    final actor = SessionScope.of(context);
    final saved = await workflowForm(context, 'Nouveau client', [
      workflowText('Code client', (value) => code = value, required: true),
      workflowText('Nom du client', (value) => name = value, required: true),
      workflowSelect('Type de client', _customerTypes, (value) => type = value!,
          initial: type),
      workflowText('Téléphone', (value) => phone = value),
      workflowText('Adresse e-mail', (value) => email = value),
      workflowMoney('Plafond de crédit en FCFA', (value) => credit = value,
          initial: 0),
    ], () async {
      await sales.createCustomer(
          code: code,
          name: name,
          type: type,
          phone: nonEmpty(phone),
          email: nonEmpty(email),
          creditLimitMinor: credit,
          actor: actor);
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
    final productOptions = {
      for (final product in data.products.values)
        product.id: '${product.sku} · ${product.name}',
    };
    var tariff = SaleTariff.retail;

    Widget lineFields(_SaleLine line, StateSetter refresh) {
      final product = data.products[line.product];
      final unit = line.unit;
      final catalogPrice = product?.priceFor(tariff);
      final suggestion =
          catalogPrice == null ? null : catalogPrice * (unit?.stockFactor ?? 1);
      final price = suggestion != null &&
              suggestion.isFinite &&
              (suggestion > 0 || catalogPrice == 0)
          ? suggestion
          : null;
      final conversions = data.conversions[line.product] ?? const [];
      return Column(
        key: ObjectKey(line),
        spacing: 8,
        children: [
          const Divider(),
          Row(children: [
            Expanded(
              child: KeyedSubtree(
                key: ValueKey(line.product),
                child: workflowSelect(
                    'Produit', productOptions, (value) => line.product = value,
                    initial: line.product,
                    changed: (value) =>
                        refresh(() => line.selectProduct(value))),
              ),
            ),
            if (BarcodeScanButton.isSupported)
              BarcodeScanButton(onScanned: (code) {
                final shared = data.sharedCodes[code];
                final matches = data.products.values
                    .where((product) =>
                        product.barcode == code ||
                        product.id == shared?.productId)
                    .toList();
                refresh(() {
                  if (matches.length == 1) {
                    final scanned = matches.single;
                    line.selectProduct(scanned.id);
                    if (shared != null) {
                      final unit = shared.unit.toLowerCase();
                      final conversion = data.conversions[scanned.id]
                          ?.where((candidate) =>
                              candidate.name.toLowerCase() == unit &&
                              candidate.stockFactor == shared.stockFactor)
                          .firstOrNull;
                      if (conversion == null &&
                          (unit != scanned.unit.toLowerCase() ||
                              shared.stockFactor != 1)) {
                        line.selectProduct(null);
                        line.scanError =
                            'La conversion de ce code a changé. Choisis le produit et son unité.';
                      } else {
                        line.unit = conversion;
                      }
                    }
                  } else {
                    line.scanError = matches.isEmpty
                        ? 'Aucun produit actif ne correspond à ce code.'
                        : 'Plusieurs produits correspondent à ce code. Choisis le produit dans la liste.';
                  }
                });
              }),
            if (lines.length > 1)
              IconButton(
                tooltip: 'Retirer cette ligne',
                onPressed: () => refresh(() => lines.remove(line)),
                icon: const Icon(Icons.remove_circle_outline),
              ),
          ]),
          if (line.scanError case final message?)
            Align(
              alignment: Alignment.centerLeft,
              child: Semantics(liveRegion: true, child: Text(message)),
            ),
          if (product != null && conversions.isNotEmpty)
            ProductUnitPicker(
              key: ValueKey((product.id, unit?.id)),
              label: 'Unité de vente',
              stockUnit: product.unit,
              units: conversions,
              selected: unit,
              onChanged: (unit) => refresh(() => line.unit = unit),
            ),
          Row(spacing: 8, children: [
            Expanded(
                child: workflowNumber(
                    'Quantité', (value) => line.quantity = value,
                    initial: '1', positive: true)),
            Expanded(
                child: KeyedSubtree(
              key: ValueKey((line.product, unit?.id, tariff)),
              child: workflowNumber(
                  'Prix unitaire', (value) => line.price = value,
                  initial: price?.toString(),
                  helper: unit == null ? null : 'Pour 1 ${unit.name}'),
            )),
          ]),
          if (product != null && price == null)
            Align(
              alignment: Alignment.centerLeft,
              child: Text('Saisis le prix pour le tarif « ${tariff.label} ».'),
            ),
          Row(spacing: 8, children: [
            Expanded(
                child: workflowNumber(
                    'Remise (%)', (value) => line.discount = value,
                    initial: '0', maximum: 100)),
            Expanded(
                child: workflowNumber('Taxe (%)', (value) => line.tax = value,
                    initial: '0', maximum: 100)),
          ]),
        ],
      );
    }

    final saved = await workflowForm(
        context, isSale ? 'Nouvelle vente' : 'Nouveau devis', [
      workflowText('Numéro du document', (value) => number = value,
          required: true),
      workflowSelect('Client', data.customers, (value) => customer = value,
          emptyLabel: 'Client de passage'),
      if (isSale) ...sale.fields(),
      StatefulBuilder(
        builder: (context, setLines) => Column(
          spacing: 8,
          children: [
            DropdownButtonFormField<SaleTariff>(
              initialValue: tariff,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Tarif de vente'),
              items: [
                for (final choice in SaleTariff.values)
                  DropdownMenuItem(value: choice, child: Text(choice.label)),
              ],
              onChanged: (value) {
                if (value != null) setLines(() => tariff = value);
              },
            ),
            for (final line in lines) lineFields(line, setLines),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => setLines(() => lines.add(_SaleLine(null))),
                icon: const Icon(Icons.add),
                label: const Text('Ajouter une ligne'),
              ),
            ),
          ],
        ),
      ),
      workflowText('Notes', (value) => notes = value),
    ], () async {
      await sales.createDocument(
        number: number,
        type: isSale ? 'SALE' : 'QUOTE',
        customerId: customer,
        locationId: isSale ? sale.location : null,
        tariff: tariff,
        paymentMode: isSale ? sale.mode : null,
        notes: nonEmpty(notes),
        lines: [
          for (final line in lines)
            SaleLineInput(
                productId: line.product!,
                quantity: line.quantity,
                unitPrice: line.price,
                conversionId: line.unit?.id,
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
      final tariff = SaleTariff.fromCode(doc['pricing_tier']);
      final session = SessionScope.of(context);
      final lines = await sales.documentLines(id);
      final pos = session == null ? null : PosRepository(session);
      final returns = pos == null || doc['status'] != 'VALIDATED'
          ? <DatabaseRow>[]
          : await pos.returns(id);
      if (!context.mounted) return;
      final isSale = doc['document_type'] == 'SALE';
      final hasReservation = doc['stock_reserved'] == 1;
      final canAct = doc['status'] == 'DRAFT' &&
          doc['credit_state'] == null &&
          (session?.can('sales.create') ?? true) &&
          (isSale || data.locations.isNotEmpty);
      final canReturn = isSale &&
          doc['status'] == 'VALIDATED' &&
          lines.isNotEmpty &&
          (session?.can('sales.return') ?? false);
      final canIssue = isSale &&
          doc['status'] == 'VALIDATED' &&
          session != null &&
          session.can('documents.issue');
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
                      _documentStatus(doc),
                      if (hasReservation) 'Stock réservé',
                      doc['customer_name'],
                      doc['location_name'],
                      tariff == null
                          ? _channels[doc['sale_channel']]
                          : 'Tarif · ${tariff.label}',
                      _paymentModes[doc['payment_mode']]
                    ].whereType<String>().join(' · ')),
                    if (doc['credit_due_on'] case final String due)
                      Text('Échéance $due'),
                    if (doc['credit_issue'] case final String issue)
                      Text(issue),
                    for (final (line, unit) in lines
                        .map((line) => (line, OrderLineUnit.fromRow(line))))
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(line['product_name'] as String),
                        subtitle: Text(
                            "${quantityText(unit.enteredQuantity ?? line['quantity'] as num)} ${unit.name}"),
                        trailing: Text(formatAmount(
                            amountInMinorUnits(line['line_total'] as num))),
                      ),
                    Text(
                        "Total ${formatAmount(amountInMinorUnits(doc['grand_total'] as num))}"),
                    if (canIssue)
                      workflowAction(
                        'Facture PDF',
                        Icons.picture_as_pdf_outlined,
                        () => openCommercialDocument(dialog, session,
                            CommercialDocumentKind.invoice, id),
                      ),
                    for (final item in returns)
                      ListTile(
                        title: Text(
                            "Retour ${item['number']} · ${item['product_name']}"),
                        subtitle: canIssue && canReturn
                            ? const Text('Ouvrir l’avoir PDF')
                            : null,
                        onTap: canIssue && canReturn
                            ? () => openCommercialDocument(
                                dialog,
                                session,
                                CommercialDocumentKind.creditNote,
                                item['id'] as String)
                            : null,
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
            if (isSale && canAct)
              OutlinedButton(
                onPressed: () => Navigator.pop(
                    dialog, hasReservation ? 'RELEASE' : 'RESERVE'),
                child: Text(
                    hasReservation ? 'Libérer le stock' : 'Réserver le stock'),
              ),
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
      if (act == 'RESERVE' || act == 'RELEASE') {
        final reserve = act == 'RESERVE';
        final saved = await workflowForm(
          context,
          reserve ? 'Réserver le stock' : 'Libérer le stock',
          [
            Text(reserve
                ? 'Les quantités de cette vente seront réservées à son emplacement. La sortie physique sera enregistrée à la validation.'
                : 'Les quantités de cette vente seront de nouveau disponibles pour les autres opérations.'),
          ],
          () => reserve
              ? sales.reserveStock(id, actor: session)
              : sales.releaseStock(id, actor: session),
          submitLabel: reserve ? 'Réserver' : 'Libérer',
        );
        if (saved) reload();
        return;
      }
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
        if (tariff != null) Text('Tarif du devis · ${tariff.label}'),
        ...sale.fields(includeChannel: tariff == null),
      ], () async {
        await sales.convertQuoteToSale(
            quoteId: id,
            saleNumber: number,
            locationId: sale.location!,
            channel: tariff == null ? sale.channel : null,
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

  List<Widget> fields({bool includeChannel = false}) => [
        workflowSelect(
            'Emplacement de vente', locations, (value) => location = value,
            initial: locations.keys.firstOrNull),
        if (includeChannel)
          workflowSelect(
              'Canal de vente', _channels, (value) => channel = value!,
              initial: channel),
        workflowSelect('Mode de vente', _paymentModes, (value) => mode = value!,
            initial: mode),
      ];
}

class _SaleLine {
  _SaleLine(this.product);

  String? product;
  ProductUnit? unit;
  String? scanError;
  double quantity = 1, price = 0, discount = 0, tax = 0;

  void selectProduct(String? id) {
    if (product != id) unit = null;
    product = id;
    scanError = null;
  }
}
