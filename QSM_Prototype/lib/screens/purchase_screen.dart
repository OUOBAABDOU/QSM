import 'package:flutter/material.dart';

import '../data/app_database.dart';
import '../data/product_units_repository.dart';
import '../data/purchase_repository.dart';
import '../data/stock_repository.dart';
import '../data/supplier_returns_repository.dart';
import '../models/product_unit.dart';
import '../widgets/purchase_forms.dart';
import '../widgets/save_dialog.dart';
import '../widgets/session_scope.dart';
import 'expense_and_supplier_return_screens.dart';
import 'supplier_billing_panel.dart';

typedef _PurchaseData = ({
  List<Map<String, Object?>> orders,
  List<Map<String, Object?>> suppliers,
  List<Map<String, Object?>> products,
  List<Map<String, Object?>> locations,
  Map<String, List<ProductUnit>> conversions,
});

class PurchaseScreen extends StatefulWidget {
  const PurchaseScreen({super.key});

  @override
  State<PurchaseScreen> createState() => _PurchaseScreenState();
}

class _PurchaseScreenState extends State<PurchaseScreen> {
  final _repository = PurchaseRepository(AppDatabase.instance.db);
  final _stock = StockRepository();
  String _supplierSearch = '';
  bool _orderOpen = false;
  late Future<_PurchaseData> _data = _load();

  Future<_PurchaseData> _load() async {
    final (orders, suppliers, products, locations, conversions) = await (
      _repository.purchaseOrders(),
      _repository.suppliers(),
      _stock.products(),
      _stock.locations(),
      ProductUnitsRepository(_repository.db).byProduct(),
    ).wait;
    return (
      orders: orders,
      suppliers: suppliers,
      products: products,
      locations: locations,
      conversions: conversions,
    );
  }

  Future<void> _showForm(Widget form) async {
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => form,
    );
    if (mounted && saved == true) {
      setState(() {
        _data = _load();
      });
    }
  }

  Future<void> _showOrder(Map<String, Object?> order) async {
    if (_orderOpen) return;
    _orderOpen = true;
    try {
      final id = order['id'] as String;
      final (lines, receipts, locations) = await (
        _repository.orderDetails(id),
        _repository.receiptHistory(purchaseOrderId: id),
        _stock.locations(),
      ).wait;
      if (!mounted) return;
      final pending =
          lines.where((line) => remainingQuantity(line) > 0).toList();
      final status = order['status'];
      final canReceive =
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
                        "${quantityText(unit.enteredQuantity ?? line['quantity_ordered'] as num)} ${unit.name} reçus",
                      ),
                      trailing: Text(
                        (unit.enteredUnitPrice ?? line['unit_cost'] as num)
                            .toStringAsFixed(2),
                      ),
                    ),
                  if (receipts.isNotEmpty) ...[
                    const Divider(),
                    Text('Bons de réception',
                        style: Theme.of(dialogContext).textTheme.titleSmall),
                    for (final receipt in receipts)
                      Text(
                        "${receipt['receipt_number']} · ${receipt['location_name']} · "
                        "${(receipt['received_at'] as String).split('T').first}",
                      ),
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
        final lots =
            await _repository.db.query('stock_lots', orderBy: 'lot_number');
        if (!mounted) return;
        await _showForm(PurchaseReceiptForm(
          repository: _repository,
          orderId: id,
          lines: pending,
          locations: locations,
          lots: lots,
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
          bottom: TabBar(tabs: [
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
        Expanded(
          child: data.orders.isEmpty
              ? const Center(child: Text('Aucune commande.'))
              : ListView.separated(
                  itemCount: data.orders.length,
                  separatorBuilder: (context, index) =>
                      const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final order = data.orders[index];
                    return ListTile(
                      title: Text(order['order_number'] as String),
                      subtitle: Text(
                          "${order['supplier_name']} · ${_statusLabel(order['status'])}"),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => _showOrder(order),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _suppliers(_PurchaseData data) {
    final search = _supplierSearch.trim().toLowerCase();
    final suppliers = data.suppliers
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
                      supplier['email']
                    ]
                        .whereType<String>()
                        .where((value) => value.isNotEmpty)
                        .join(' · ');
                    return ListTile(
                      title: Text(supplier['name'] as String),
                      subtitle: Text(details),
                      trailing: IconButton(
                        tooltip: 'Modifier le fournisseur',
                        onPressed: () => _showForm(SupplierForm(
                            repository: _repository, supplier: supplier)),
                        icon: const Icon(Icons.edit_outlined),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
