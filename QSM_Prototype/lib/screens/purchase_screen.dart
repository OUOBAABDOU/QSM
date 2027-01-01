import 'package:flutter/material.dart';

import '../data/app_database.dart';
import '../data/currency_settings.dart';
import '../data/mobile_store_scope.dart';
import '../data/product_units_repository.dart';
import '../data/purchase_repository.dart';
import '../data/shared_purchase_operations.dart';
import '../data/stock_repository.dart';
import '../data/store_sync_repository.dart';
import '../data/supplier_returns_repository.dart';
import '../models/product_unit.dart';
import '../widgets/purchase_forms.dart';
import '../widgets/save_dialog.dart';
import '../widgets/session_scope.dart';
import '../widgets/workflow_widgets.dart';
import 'expense_and_supplier_return_screens.dart';
import 'supplier_billing_panel.dart';

typedef _PurchaseData = ({
  List<Map<String, Object?>> orders,
  List<Map<String, Object?>> suppliers,
  List<Map<String, Object?>> allSuppliers,
  List<Map<String, Object?>> products,
  List<Map<String, Object?>> locations,
  Map<String, List<ProductUnit>> conversions,
  MobileStoreScope scope,
  List<Map<String, Object?>> submissions,
  String? syncIssue,
  String currencyCode,
});

class PurchaseScreen extends StatefulWidget {
  const PurchaseScreen(
      {super.key, this.startOrder = false, this.simplified = false});
  final bool startOrder;
  final bool simplified;

  @override
  State<PurchaseScreen> createState() => _PurchaseScreenState();
}

class _PurchaseScreenState extends State<PurchaseScreen> {
  final _repository = PurchaseRepository(AppDatabase.instance.db);
  final _stock = StockRepository();
  String _supplierSearch = '';
  bool _orderOpen = false;
  bool _started = false;
  late Future<_PurchaseData> _data = _load();

  @override
  void initState() {
    super.initState();
    StoreSyncRepository.updates.addListener(_reload);
  }

  @override
  void dispose() {
    StoreSyncRepository.updates.removeListener(_reload);
    super.dispose();
  }

  void _reload() {
    final data = _load();
    setState(() {
      _data = data;
    });
  }

  Future<_PurchaseData> _load() async {
    final scope = await MobileStoreScope.of(_repository.db);
    final shared = scope == MobileStoreScope.guest
        ? await _repository.sharedStatus()
        : (submissions: const <Map<String, Object?>>[], issue: null);
    final (orders, suppliers, allSuppliers, products, locations, conversions) = await (
      _repository.purchaseOrders(),
      _repository.suppliers(),
      _repository.allSuppliers(),
      _stock.products(),
      _stock.locations(),
      ProductUnitsRepository(_repository.db).byProduct(),
    ).wait;
    return (
      orders: orders,
      suppliers: suppliers,
      allSuppliers: allSuppliers,
      products: products,
      locations: locations,
      conversions: conversions,
      scope: scope,
      submissions: shared.submissions,
      syncIssue: shared.issue,
      currencyCode: await configuredCurrencyCode(_repository.db),
    );
  }

  Future<void> _showForm(Widget form) async {
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => form,
    );
    if (mounted && saved == true) _reload();
  }

  Future<void> _showOrder(
      Map<String, Object?> order, MobileStoreScope scope, String currencyCode) async {
    if (_orderOpen) return;
    _orderOpen = true;
    try {
      final id = order['id'] as String;
      final (lines, receipts, receiptLines, locations) = await (
        _repository.orderDetails(id),
        _repository.receiptHistory(purchaseOrderId: id),
        _repository.receiptDetails(id),
        _stock.locations(),
      ).wait;
      if (!mounted) return;
      final pending =
          lines.where((line) => remainingQuantity(line) > 0).toList();
      final status = order['status'];
      final localOnly =
          scope == MobileStoreScope.guest && order['shared_store_id'] == null;
      final canReceive = !localOnly &&
          (status == 'ORDERED' || status == 'PARTIALLY_RECEIVED') &&
          pending.isNotEmpty &&
          locations.isNotEmpty;
      final startReceipt = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text("Commande ${order['order_number']}"),
          content: SizedBox(
            width: 580,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 8,
                children: [
                  Text("${order['supplier_name']} · ${_statusLabel(status)}"),
                  if (localOnly && pending.isNotEmpty)
                    const Text(
                        'Retrouve cette commande sur l’hôte pour réceptionner le reliquat.'),
                  if (order['notes'] case final String notes
                      when notes.isNotEmpty)
                    Text(notes),
                  const Divider(),
                  for (final (line, unit) in lines
                      .map((line) => (line, OrderLineUnit.fromRow(line))))
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text("${line['sku']} · ${line['product_name']}"),
                      subtitle: Text(
                        "${quantityText(unit.displayQuantity(line['quantity_received'] as num))} sur "
                        "${quantityText(unit.enteredQuantity ?? line['quantity_ordered'] as num)} ${unit.name} reçus\n"
                        "Reste ${quantityText(unit.displayQuantity(remainingQuantity(line)))} ${unit.name} à recevoir",
                      ),
                      trailing: Text(
                        (unit.enteredUnitPrice ?? line['unit_cost'] as num)
                            .toStringAsFixed(2) + ' $currencyCode',
                      ),
                    ),
                  if (receipts.isNotEmpty) ...[
                    const Divider(),
                    Text('Bons de réception',
                        style: Theme.of(dialogContext).textTheme.titleSmall),
                    for (final receipt in receipts) ...[
                      Text(
                        "${receipt['receipt_number']} · ${receipt['location_name']} · "
                        "${(receipt['received_at'] as String).split('T').first}",
                        style: Theme.of(dialogContext).textTheme.labelLarge,
                      ),
                      for (final line in receiptLines
                          .where((line) => line['receipt_id'] == receipt['id']))
                        Text(
                            "${line['sku']} · ${quantityText(line['quantity'] as num)} ${line['unit']}"),
                    ],
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Fermer'),
            ),
            if (canReceive)
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('Réceptionner'),
              ),
          ],
        ),
      );
      if (mounted && startReceipt == true) {
        final lots = scope == MobileStoreScope.standalone
            ? await _repository.db.query('stock_lots', orderBy: 'lot_number')
            : const <Map<String, Object?>>[];
        if (!mounted) return;
        await _showForm(PurchaseReceiptForm(
          repository: _repository,
          orderId: id,
          lines: pending,
          locations: locations,
          lots: widget.simplified ? const [] : lots,
          defaultLocation: order['destination_location_id'] as String?,
        ));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Impossible de charger la commande. $error')),
        );
      }
    } finally {
      _orderOpen = false;
    }
  }

  String _statusLabel(Object? status) => switch (status) {
        'ORDERED' => 'Commandée',
        'PARTIALLY_RECEIVED' => 'Réception partielle',
        'RECEIVED' => 'Réceptionnée',
        'DRAFT' => 'Brouillon',
        'CANCELLED' => 'Annulée',
        _ => status.toString(),
      };

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    return DefaultTabController(
      length: session == null ? 3 : 4,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Achats'),
          bottom: TabBar(isScrollable: true, tabs: [
            const Tab(text: 'Commandes'),
            const Tab(text: 'Fournisseurs'),
            const Tab(text: 'Factures fournisseurs'),
            if (session != null) const Tab(text: 'Retours fournisseurs'),
          ]),
        ),
        body: FutureBuilder<_PurchaseData>(
          future: _data,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Center(
                  child: Text('Chargement impossible. ${snapshot.error}'));
            }
            final data = snapshot.data;
            if (data == null)
              return const Center(child: CircularProgressIndicator());
            return TabBarView(children: [
              _orders(data),
              _suppliers(data),
              const SupplierBillingPanel(),
              if (session != null)
                SupplierReturnsPanel(
                    repository: SupplierReturnsRepository(session)),
            ]);
          },
        ),
      ),
    );
  }

  Widget _orders(_PurchaseData data) {
    final canOrder = data.suppliers.isNotEmpty && data.products.isNotEmpty;
    if (widget.startOrder && !_started && canOrder) {
      _started = true;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        try {
          await SessionScope.of(context)?.check('purchases.manage');
          if (!mounted) return;
          await _showForm(PurchaseOrderForm(
            repository: _repository,
            suppliers: data.suppliers,
            products: data.products,
            locations: data.locations,
            conversions: data.conversions,
          ));
        } catch (error) {
          if (mounted) {
            ScaffoldMessenger.of(context)
                .showSnackBar(SnackBar(content: Text(error.toString())));
          }
        }
      });
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: canOrder
                    ? () => _showForm(PurchaseOrderForm(
                          repository: _repository,
                          suppliers: data.suppliers,
                          products: data.products,
                          locations: data.locations,
                          conversions: data.conversions,
                        ))
                    : null,
                icon: const Icon(Icons.add),
                label: const Text('Nouvelle commande'),
              ),
              if (data.suppliers.isEmpty)
                const Text(
                    'Ajoutez un fournisseur dans l’onglet Fournisseurs.'),
              if (data.products.isEmpty)
                const Text('Ajoutez un produit au catalogue.'),
            ],
          ),
        ),
        if (data.scope == MobileStoreScope.guest)
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
                'Les commandes et les réceptions saisies ici sont validées par le téléphone hôte.'),
          ),
        if (data.syncIssue case final String issue)
          ListTile(
            leading: const Icon(Icons.warning_amber_outlined),
            title: Text(issue),
          ),
        Expanded(
          child: data.orders.isEmpty && data.submissions.isEmpty
              ? const Center(child: Text('Aucune commande.'))
              : ListView.separated(
                  itemCount: data.submissions.length + data.orders.length,
                  separatorBuilder: (context, index) =>
                      const Divider(height: 1),
                  itemBuilder: (context, index) {
                    if (index < data.submissions.length) {
                      return _submissionTile(data.submissions[index]);
                    }
                    final order = data.orders[index - data.submissions.length];
                    return ListTile(
                      title: Text(order['order_number'] as String),
                      subtitle: Text(
                          "${order['supplier_name']} · ${_statusLabel(order['status'])}"),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => _showOrder(order, data.scope, data.currencyCode),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _submissionTile(Map<String, Object?> submission) {
    final type =
        submission['kind'] == purchaseOrderOperation ? 'Commande' : 'Réception';
    final (status, icon) = switch (submission['state']) {
      'REVIEW' => ('À vérifier', Icons.warning_amber_outlined),
      'SYNCED' => ('Validée par l’hôte · affichage en cours', Icons.sync),
      _ => ('En attente d’envoi', Icons.schedule),
    };
    final reason = submission['review_reason'] as String?;
    return ListTile(
      leading: Icon(icon),
      title: Text("$type ${submission['reference']}"),
      subtitle: Text(reason == null ? status : '$status · $reason'),
    );
  }

  Widget _suppliers(_PurchaseData data) {
    final search = _supplierSearch.trim().toLowerCase();
    final suppliers = data.allSuppliers
        .where(
          (supplier) => ['code', 'name', 'phone'].any(
            (key) =>
                (supplier[key] as String? ?? '').toLowerCase().contains(search),
          ),
        )
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: () =>
                    _showForm(SupplierForm(repository: _repository)),
                icon: const Icon(Icons.add),
                label: const Text('Nouveau fournisseur'),
              ),
              SizedBox(
                width: 320,
                child: TextFormField(
                  initialValue: _supplierSearch,
                  onChanged: (value) => setState(() => _supplierSearch = value),
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    labelText: 'Rechercher un fournisseur',
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: suppliers.isEmpty
              ? const Center(child: Text('Aucun fournisseur à afficher.'))
              : ListView.separated(
                  itemCount: suppliers.length,
                  separatorBuilder: (context, index) =>
                      const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final supplier = suppliers[index];
                    final details = [
                      supplier['code'],
                      supplier['phone'],
                      supplier['email'],
                      if (supplier['active'] != 1) 'Inactif'
                    ]
                        .whereType<String>()
                        .where((value) => value.isNotEmpty)
                        .join(' · ');
                    return ListTile(
                      title: Text(supplier['name'] as String),
                      subtitle: Text(details),
                      trailing: PopupMenuButton<String>(
                        tooltip: 'Gérer le fournisseur',
                        onSelected: (action) async {
                          if (action == 'edit') {
                            await _showForm(SupplierForm(
                                repository: _repository, supplier: supplier));
                          } else {
                            await _setSupplierActive(
                                supplier, supplier['active'] != 1);
                          }
                        },
                        itemBuilder: (_) => [
                          const PopupMenuItem(
                              value: 'edit', child: Text('Modifier')),
                          PopupMenuItem(
                            value: 'toggle',
                            child: Text(supplier['active'] == 1
                                ? 'Désactiver'
                                : 'Réactiver'),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Future<void> _setSupplierActive(
      Map<String, Object?> supplier, bool active) async {
    if (await workflowForm(
      context,
      active ? 'Réactiver le fournisseur' : 'Désactiver le fournisseur',
      [
        Text(supplier['name'] as String),
        Text(active
            ? 'Ce fournisseur pourra être choisi dans les nouvelles commandes.'
            : 'Ce fournisseur ne sera plus proposé dans les nouvelles commandes. Les factures et commandes existantes sont conservées.'),
      ],
      () => _repository.updateSupplier(supplier['id'] as String,
          {'active': active ? 1 : 0}),
      submitLabel: active ? 'Réactiver' : 'Désactiver',
    )) {
      _reload();
    }
  }
}
