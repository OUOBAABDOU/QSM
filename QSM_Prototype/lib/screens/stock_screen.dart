import 'package:flutter/material.dart';

import '../data/security_repository.dart';
import '../data/product_repository.dart';
import '../data/stock_repository.dart';
import '../data/store_sync_repository.dart';
import '../core/theme/qsm_colors.dart';
import '../models/stock_movement.dart';
import '../widgets/product_form.dart';
import '../widgets/save_dialog.dart';
import '../widgets/store_sync_panel.dart';

typedef _StockData = ({
  List<Map<String, Object?>> balances,
  List<Map<String, Object?>> products,
  List<Map<String, Object?>> locations,
  List<StockMovement> history,
  StoreSyncStatus? sync,
});

enum _Movement {
  receipt('Entrée de stock'),
  issue('Sortie de stock'),
  transfer('Transfert de stock');

  const _Movement(this.label);
  final String label;
}

class StockScreen extends StatefulWidget {
  const StockScreen({super.key, this.session, this.simplified = false});

  final QsmSession? session;
  final bool simplified;

  @override
  State<StockScreen> createState() => _StockScreenState();
}

class _StockScreenState extends State<StockScreen> {
  final _repository = StockRepository();
  late final StoreSyncRepository? _sync = widget.session == null
      ? null
      : StoreSyncRepository(widget.session!, forCash: false);
  String? _historyProduct;
  String? _historyLocation;
  late Future<_StockData> _data = _load();

  @override
  void initState() {
    super.initState();
    if (_sync != null) StoreSyncRepository.updates.addListener(_reload);
  }

  @override
  void dispose() {
    StoreSyncRepository.updates.removeListener(_reload);
    super.dispose();
  }

  Future<_StockData> _load() async {
    final (balances, products, locations, history, sync) = await (
      _repository.balances(),
      _repository.products(),
      _repository.locations(),
      _repository.history(
          productId: _historyProduct, locationId: _historyLocation),
      _loadSync(),
    ).wait;
    return (
      balances: balances,
      products: products,
      locations: locations,
      history: history,
      sync: sync,
    );
  }

  Future<StoreSyncStatus?> _loadSync() async => _sync?.status();

  void _reload() {
    final data = _load();
    setState(() {
      _data = data;
    });
  }

  Future<void> _addProduct() async {
    final session = widget.session;
    if (session == null) return;
    try {
      await session.check('products.manage');
      final products = ProductRepository();
      final categories = await products.categories();
      if (!mounted) return;
      final saved = await showDialog<bool>(
        context: context,
        builder: (_) => ProductForm(
          repository: products,
          categories: categories,
          simplified: widget.simplified,
        ),
      );
      if (saved == true) _reload();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<void> _record(_Movement movement, _StockData data) async {
    var product = data.products.first['id'] as String;
    var from = data.locations.first['id'] as String;
    var to = data.locations.last['id'] as String;
    var quantity = 1.0;
    String? reference;
    String? note;
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => SaveDialog(
        permission: 'stock.adjust',
        title: movement.label,
        submitLabel: 'Valider',
        onSave: () => switch (movement) {
          _Movement.receipt => _repository.receive(
              productId: product,
              locationId: from,
              quantity: quantity,
              reference: reference,
              note: note,
              actor: widget.session,
            ),
          _Movement.issue => _repository.issue(
              productId: product,
              locationId: from,
              quantity: quantity,
              reference: reference,
              note: note,
            ),
          _Movement.transfer => _repository.transfer(
              productId: product,
              fromLocationId: from,
              toLocationId: to,
              quantity: quantity,
              reference: reference,
              note: note,
              actor: widget.session,
            ),
        },
        content: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 12,
          children: [
            _selection(
              'Produit',
              product,
              data.products,
              _productLabel,
              (value) => product = value,
            ),
            _selection(
              movement == _Movement.receipt
                  ? 'Lieu de réception'
                  : 'Lieu de départ',
              from,
              data.locations,
              _locationLabel,
              (value) => from = value,
            ),
            if (movement == _Movement.transfer)
              _selection(
                'Lieu d’arrivée',
                to,
                data.locations,
                _locationLabel,
                (value) => to = value,
              ),
            TextFormField(
              initialValue: '1',
              decoration: const InputDecoration(labelText: 'Quantité'),
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              validator: positiveQuantity,
              onSaved: (value) => quantity = parseDecimal(value)!,
            ),
            TextFormField(
              decoration:
                  const InputDecoration(labelText: 'Référence (facultative)'),
              onSaved: (value) => reference = value?.trim(),
            ),
            TextFormField(
              decoration:
                  const InputDecoration(labelText: 'Note (facultative)'),
              onSaved: (value) => note = value?.trim(),
            ),
          ],
        ),
      ),
    );
    if (mounted && saved == true) {
      _reload();
    }
  }

  String _productLabel(Map<String, Object?> product) =>
      "${product['sku']} · ${product['name']}";

  String _locationLabel(Map<String, Object?> location) =>
      location['name'] as String;

  Widget _selection(
    String label,
    String initial,
    List<Map<String, Object?>> rows,
    String Function(Map<String, Object?>) labelFor,
    ValueChanged<String> onSaved,
  ) {
    return DropdownButtonFormField<String>(
      initialValue: initial,
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: rows
          .map((row) => DropdownMenuItem(
                value: row['id'] as String,
                child: Text(labelFor(row), overflow: TextOverflow.ellipsis),
              ))
          .toList(),
      onChanged: (_) {},
      onSaved: (value) => onSaved(value!),
    );
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: FutureBuilder<_StockData>(
        future: _data,
        builder: (context, snapshot) {
          final data = snapshot.data;
          return Scaffold(
            appBar: AppBar(
              title: const Text('Gestion des stocks'),
              actions: [
                if (widget.session?.can('products.manage') ?? false)
                  if (MediaQuery.sizeOf(context).width >= 800)
                    TextButton.icon(
                      onPressed: _addProduct,
                      icon: const Icon(Icons.add_box_outlined),
                      label: const Text('Ajouter un produit'),
                    ),
                PopupMenuButton<_Movement>(
                  enabled: data != null &&
                      data.products.isNotEmpty &&
                      data.locations.isNotEmpty,
                  tooltip: 'Nouveau mouvement',
                  onSelected: (movement) => _record(movement, data!),
                  itemBuilder: (_) => _Movement.values
                      .where((movement) =>
                          !widget.simplified || movement != _Movement.transfer)
                      .map((movement) => PopupMenuItem(
                            value: movement,
                            enabled: movement != _Movement.transfer ||
                                (data?.locations.length ?? 0) >= 2,
                            child: Text(movement.label),
                          ))
                      .toList(),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: MediaQuery.sizeOf(context).width >= 800
                        ? const Row(
                            mainAxisSize: MainAxisSize.min,
                            spacing: 6,
                            children: [
                                Icon(Icons.add),
                                Text('Nouveau mouvement'),
                              ])
                        : const Icon(Icons.add),
                  ),
                ),
              ],
              bottom: const TabBar(
                  tabs: [Tab(text: 'État du stock'), Tab(text: 'Historique')]),
            ),
            body: snapshot.hasError
                ? Center(
                    child: Text('Chargement impossible. ${snapshot.error}'))
                : data == null
                    ? const Center(child: CircularProgressIndicator())
                    : Column(children: [
                        if (!widget.simplified && data.sync != null)
                          Padding(
                              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                              child: StoreSyncPanel(
                                  status: data.sync!,
                                  repository: _sync!,
                                  reload: _reload)),
                        Expanded(
                            child: TabBarView(children: [
                          _balances(data.balances),
                          _history(data)
                        ])),
                      ]),
            floatingActionButton: MediaQuery.sizeOf(context).width < 800 &&
                    (widget.session?.can('products.manage') ?? false)
                ? FloatingActionButton.extended(
                    onPressed: _addProduct,
                    icon: const Icon(Icons.add_box_outlined),
                    label: const Text('Ajouter un produit'),
                  )
                : null,
          );
        },
      ),
    );
  }

  Widget _balances(List<Map<String, Object?>> rows) {
    if (rows.isEmpty)
      return const Center(
          child:
              Text('Créez un produit dans le catalogue pour gérer son stock.'));
    return LayoutBuilder(builder: (context, constraints) {
      if (constraints.maxWidth >= 650) return _balanceTable(rows);
      return ListView.separated(
        itemCount: rows.length,
        separatorBuilder: (context, index) => const Divider(height: 1),
        itemBuilder: (context, index) {
          final row = rows[index];
          final unit = row['unit'];
          final physical = quantityText(row['quantity'] as num);
          final reserved = quantityText(row['reserved_quantity'] as num);
          final available = quantityText(row['available_quantity'] as num);
          final minimum = quantityText(row['min_stock'] as num);
          return Card(
            margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: ListTile(
              title: Text("${row['sku']} · ${row['name']}"),
              subtitle: Text(
                "${row['location_name']}\n"
                '${widget.simplified ? 'Disponible $available $unit' : 'Physique $physical $unit · Réservé $reserved · Disponible $available'}\n'
                'Seuil $minimum',
              ),
              trailing: _stockStatus(row),
            ),
          );
        },
      );
    });
  }

  Widget _balanceTable(List<Map<String, Object?>> rows) {
    return SingleChildScrollView(
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          columns: [
            const DataColumn(label: Text('Référence')),
            const DataColumn(label: Text('Produit')),
            const DataColumn(label: Text('Emplacement')),
            if (!widget.simplified)
              const DataColumn(label: Text('Physique'), numeric: true),
            if (!widget.simplified)
              const DataColumn(label: Text('Réservé'), numeric: true),
            const DataColumn(label: Text('Disponible'), numeric: true),
            const DataColumn(label: Text('Seuil'), numeric: true),
            const DataColumn(label: Text('Alerte')),
          ],
          rows: rows.map((row) {
            final quantity = row['quantity'] as num;
            final minimum = row['min_stock'] as num;
            return DataRow(cells: [
              DataCell(Text(row['sku'] as String)),
              DataCell(Text(row['name'] as String)),
              DataCell(Text(row['location_name'] as String)),
              if (!widget.simplified)
                DataCell(Text("${quantityText(quantity)} ${row['unit']}")),
              if (!widget.simplified)
                DataCell(Text(quantityText(row['reserved_quantity'] as num))),
              DataCell(Text(quantityText(row['available_quantity'] as num))),
              DataCell(Text(quantityText(minimum))),
              DataCell(_stockStatus(row)),
            ]);
          }).toList(),
        ),
      ),
    );
  }

  Widget _stockStatus(Map<String, Object?> row) {
    final available = row['available_quantity'] as num;
    final minimum = row['min_stock'] as num;
    final (label, tone) = available <= 0
        ? ('Rupture', QsmTone.danger)
        : available <= minimum
            ? ('Stock faible', QsmTone.warning)
            : ('En stock', QsmTone.success);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: tone.background,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: tone.foreground,
              fontWeight: FontWeight.w700,
            ),
      ),
    );
  }

  Widget _history(_StockData data) {
    return Column(children: [
      Padding(
        padding: const EdgeInsets.all(16),
        child: Wrap(spacing: 20, runSpacing: 8, children: [
          _filter(
              'Tous les produits',
              _historyProduct,
              data.products,
              _productLabel,
              (value) => setState(() {
                    _historyProduct = value;
                    _data = _load();
                  })),
          _filter(
              'Tous les emplacements',
              _historyLocation,
              data.locations,
              _locationLabel,
              (value) => setState(() {
                    _historyLocation = value;
                    _data = _load();
                  })),
        ]),
      ),
      Expanded(
        child: data.history.isEmpty
            ? const Center(child: Text('Aucun mouvement à afficher.'))
            : ListView.separated(
                itemCount: data.history.length,
                separatorBuilder: (context, index) => const Divider(height: 1),
                itemBuilder: (_, index) {
                  final movement = data.history[index];
                  final type = switch (movement.type) {
                    'RECEIPT' => 'Entrée',
                    'ISSUE' => 'Sortie',
                    'TRANSFER_IN' => 'Transfert reçu',
                    'TRANSFER_OUT' => 'Transfert envoyé',
                    'OPENING' => 'Ouverture',
                    'ADJUSTMENT_IN' => 'Ajustement positif',
                    'ADJUSTMENT_OUT' => 'Ajustement négatif',
                    _ => movement.type,
                  };
                  final details = [
                    type,
                    movement.fromLocation,
                    movement.toLocation,
                    movement.reference,
                    movement.note,
                    movement.createdAt.split('T').first,
                  ]
                      .whereType<String>()
                      .where((value) => value.isNotEmpty)
                      .join(' · ');
                  return ListTile(
                    title: Text('${movement.sku} · ${movement.productName}'),
                    subtitle: Text(details),
                    trailing: Text(quantityText(movement.quantity)),
                  );
                },
              ),
      ),
    ]);
  }

  Widget _filter(
    String allLabel,
    String? value,
    List<Map<String, Object?>> rows,
    String Function(Map<String, Object?>) labelFor,
    ValueChanged<String?> onChanged,
  ) {
    return SizedBox(
      width: 245,
      child: DropdownButton<String>(
        isExpanded: true,
        value: value ?? '',
        onChanged: (selection) => onChanged(selection == '' ? null : selection),
        items: [
          DropdownMenuItem(value: '', child: Text(allLabel)),
          ...rows.map((row) => DropdownMenuItem(
                value: row['id'] as String,
                child: Text(labelFor(row), overflow: TextOverflow.ellipsis),
              )),
        ],
      ),
    );
  }
}
