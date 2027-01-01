import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/app_database.dart';
import '../data/currency_settings.dart';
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
import 'product_units_screen.dart';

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
  Map<String, double> availableByProduct,
  String currencyCode,
});

class SalesScreen extends StatefulWidget {
  const SalesScreen(
      {super.key,
      this.startSale = false,
      this.simplified = false,
      this.maquisMode = false,
      this.initialTabIndex = 0,
      this.onTabChanged});
  final bool startSale;
  final bool simplified;
  final bool maquisMode;
  final int initialTabIndex;
  final ValueChanged<int>? onTabChanged;

  @override
  State<SalesScreen> createState() => _SalesScreenState();
}

class _SalesScreenState extends State<SalesScreen> {
  bool _started = false;
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  final Map<String, _QuickCartEntry> _cart = {};
  String? _category;
  bool _lowStockOnly = false;
  String? _activeServiceTable;
  String? _quickCustomerId;

  @override
  void dispose() {
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sales = SalesRepository(AppDatabase.instance.db);
    final stock = StockRepository();
    final catalog = ProductRepository(executor: sales.db);
    final page = WorkflowPage<_SalesView>(
      title: widget.maquisMode
          ? 'Vente rapide · Maquis'
          : widget.simplified
              ? 'Ventes'
              : 'Ventes, devis et point de vente',
      writePermission: 'sales.create',
      refresh: StoreSyncRepository.updates,
      load: () async {
        final (
          documents,
          customers,
          products,
          locations,
          conversions,
          sharedCodes,
          stockBalances,
        ) = await (
          sales.listDocuments(),
          sales.searchCustomers(''),
          catalog.list(),
          stock.locations(),
          ProductUnitsRepository(AppDatabase.instance.db).byProduct(),
          catalog.sharedCodes(),
          stock.balances(),
        ).wait;
        final currencyCode = await configuredCurrencyCode(sales.db);
        final locationId = locations.firstOrNull?['id'] as String?;
        return (
          documents: documents,
          customers: rowOptions(
              customers, (row) => "${row['customer_code']} · ${row['name']}"),
          products: {for (final product in products) product.id: product},
          conversions: conversions,
          sharedCodes: sharedCodes,
          locations: rowOptions(locations, (row) => row['name'] as String),
          availableByProduct: {
            for (final row in stockBalances
                .where((row) => row['location_id'] == locationId))
              row['product_id'] as String:
                  (row['available_quantity'] as num).toDouble(),
          },
          currencyCode: currencyCode,
        );
      },
      content: (context, data, reload) {
        final openTableCount = data.documents
            .where((doc) =>
                doc['status'] == 'DRAFT' &&
                (doc['service_table'] as String?)?.isNotEmpty == true)
            .length;
        if (widget.startSale &&
            !widget.maquisMode &&
            !_started &&
            data.products.isNotEmpty &&
            data.locations.isNotEmpty &&
            (SessionScope.of(context)?.can('sales.create') ?? false)) {
          _started = true;
          WidgetsBinding.instance.addPostFrameCallback((_) async {
            if (!context.mounted) return;
            try {
              await SessionScope.of(context)!.check('sales.create');
              if (context.mounted) {
                await _newDocument(context, sales, data, reload, isSale: true);
              }
            } catch (error) {
              if (context.mounted) workflowError(context, error);
            }
          });
        }
        return DefaultTabController(
          initialIndex: widget.initialTabIndex,
          length: 2,
          child: Column(
            children: [
              Material(
                color: Theme.of(context).colorScheme.surface,
                child: TabBar(
                  onTap: widget.onTabChanged,
                  tabs: [
                    const Tab(
                        icon: Icon(Icons.point_of_sale), text: 'Vente rapide'),
                    Tab(
                      icon: const Icon(Icons.receipt_long_outlined),
                      text:
                          widget.simplified || widget.maquisMode
                              ? widget.maquisMode
                                  ? 'Tables · $openTableCount'
                                  : 'Historique'
                              : 'Ventes et devis',
                    ),
                  ],
                ),
              ),
              Expanded(
                child: TabBarView(
                  children: [
                    _posWorkspace(context, sales, data, reload),
                    _historyWorkspace(context, sales, data, reload),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
    if (Theme.of(context).platform != TargetPlatform.windows) return page;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.f2): _searchFocus.requestFocus,
      },
      child: Focus(autofocus: true, child: page),
    );
  }

  void _addToCart(Product product) {
    final key = _cartKey(product.id, null);
    setState(() => _cart.update(key,
        (entry) => entry.copyWith(quantity: entry.quantity + 1),
        ifAbsent: () => _QuickCartEntry(productId: product.id, quantity: 1)));
  }

  String _cartKey(String productId, String? unitId) => '$productId|${unitId ?? ''}';

  void _changeQuantity(String entryKey, int delta) {
    setState(() {
      final entry = _cart[entryKey];
      final next = (entry?.quantity ?? 0) + delta;
      if (next <= 0) {
        _cart.remove(entryKey);
      } else {
        _cart[entryKey] = entry!.copyWith(quantity: next);
      }
    });
  }

  Future<void> _enterProductQuantity(Product product, _SalesView data,
      {String? currentEntryKey, VoidCallback? reload}) async {
    final currentEntry = currentEntryKey == null ? null : _cart[currentEntryKey];
    final controller = TextEditingController(
        text: (currentEntry?.quantity ?? 1).toString());
    final conversions = data.conversions[product.id] ?? const <ProductUnit>[];
    var unitId = currentEntry?.unitId;
    if (unitId != null && !conversions.any((unit) => unit.id == unitId)) {
      unitId = null;
    }
    final result = await showDialog<({int quantity, String? unitId})>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, refresh) => AlertDialog(
          title: Text(product.name),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: controller,
                autofocus: true,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(labelText: 'Quantité'),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: Wrap(
                  spacing: 6,
                  children: [
                    for (final value in [1, 2, 6, 12])
                      ActionChip(
                        label: Text('$value'),
                        onPressed: () => controller.value = TextEditingValue(
                          text: '$value',
                          selection: TextSelection.collapsed(
                              offset: '$value'.length),
                        ),
                      ),
                  ],
                ),
              ),
              if (conversions.isNotEmpty) ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: unitId ?? '',
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Unité de vente'),
                  items: [
                    DropdownMenuItem(value: '', child: Text(product.unit)),
                    for (final unit in conversions)
                      DropdownMenuItem(
                        value: unit.id,
                        child: Text(conversionText(unit, product.unit),
                            overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (value) => refresh(() =>
                      unitId = value == null || value.isEmpty ? null : value),
                ),
              ] else ...[
                const SizedBox(height: 8),
                Text(
                    'Unité de stock : ${product.unit}. Pour vendre en casier ou carton, configure une conversion pour ce produit.'),
                if (SessionScope.of(context)?.can('products.manage') ?? true)
                  TextButton.icon(
                    onPressed: () async {
                      Navigator.pop(dialogContext);
                      if (!mounted) return;
                      await Navigator.of(context).push(MaterialPageRoute<void>(
                        builder: (_) => ProductUnitsScreen(product: product),
                      ));
                      if (mounted) reload?.call();
                    },
                    icon: const Icon(Icons.tune),
                    label: const Text('Configurer les conditionnements'),
                  ),
              ],
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Annuler')),
            FilledButton(
              onPressed: () {
                final quantity = int.tryParse(controller.text.trim());
                if (quantity != null && quantity > 0) {
                  Navigator.pop(dialogContext,
                      (quantity: quantity, unitId: unitId));
                }
              },
              child: const Text('Ajouter au panier'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    if (!mounted || result == null) return;
    final key = _cartKey(product.id, result.unitId);
    setState(() {
      final mergedQuantity = currentEntryKey != null && currentEntryKey != key
          ? result.quantity + (_cart[key]?.quantity ?? 0)
          : result.quantity;
      if (currentEntryKey != null && currentEntryKey != key) {
        _cart.remove(currentEntryKey);
      }
      _cart[key] = _QuickCartEntry(
          productId: product.id,
          quantity: mergedQuantity,
          unitId: result.unitId);
    });
  }

  Widget _posWorkspace(BuildContext context, SalesRepository sales,
      _SalesView data, VoidCallback reload) {
    final categories = data.products.values
        .map((product) => product.categoryName)
        .whereType<String>()
        .where((name) => name.trim().isNotEmpty)
        .toSet()
        .toList()
      ..sort();
    final query = _search.text.trim().toLowerCase();
    final products = data.products.values.where((product) {
      final matchesQuery = query.isEmpty ||
          product.name.toLowerCase().contains(query) ||
          product.sku.toLowerCase().contains(query) ||
          (product.barcode?.toLowerCase().contains(query) ?? false);
      final matchesCategory =
          _category == null || product.categoryName == _category;
      final available = data.availableByProduct[product.id];
      final matchesStock = !_lowStockOnly ||
          (available != null && available <= product.minStock);
      return matchesQuery && matchesCategory && matchesStock;
    }).toList();
    final cartTotal = _cart.entries.fold<int>(0, (total, entry) {
      final product = data.products[entry.value.productId];
      final conversion =
          (data.conversions[entry.value.productId] ?? const <ProductUnit>[])
          .where((unit) => unit.id == entry.value.unitId)
          .firstOrNull;
      return total +
          amountInMinorUnits((product?.salePrice ?? 0) *
              (conversion?.stockFactor ?? 1) *
              entry.value.quantity) +
          ((conversion?.consignmentMinor ?? product?.consignmentMinor ?? 0) * entry.value.quantity);
    });

    return LayoutBuilder(builder: (context, constraints) {
      final desktop = constraints.maxWidth >= 800;
      final catalog = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
            child: LayoutBuilder(builder: (context, toolbar) {
              final compact = toolbar.maxWidth < 620;
              final search = TextField(
                controller: _search,
                focusNode: _searchFocus,
                onChanged: (_) => setState(() {}),
                onSubmitted: (value) {
                  final code = value.trim().toLowerCase();
                  final match = data.products.values.where((product) =>
                      product.barcode?.toLowerCase() == code ||
                      product.sku.toLowerCase() == code);
                  if (match.length == 1) {
                    _addToCart(match.single);
                    _search.clear();
                    setState(() {});
                  }
                },
                decoration: InputDecoration(
                  hintText: widget.maquisMode
                      ? 'Rechercher un plat ou une boisson'
                      : 'Rechercher ou scanner un produit',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: BarcodeScanButton.isSupported
                      ? BarcodeScanButton(onScanned: (code) {
                          final match = data.products.values
                              .where((product) => product.barcode == code);
                          if (match.length == 1) {
                            _addToCart(match.single);
                            _search.clear();
                            setState(() {});
                          } else {
                            _search.text = code;
                            setState(() {});
                          }
                        })
                      : const Icon(Icons.usb_outlined),
                ),
              );
              final actions = Wrap(
                spacing: 4,
                runSpacing: 4,
                children: [
                  if (!widget.maquisMode)
                    FilledButton.tonalIcon(
                      onPressed:
                          data.products.isEmpty || data.locations.isEmpty
                              ? null
                              : () => _newDocument(context, sales, data, reload,
                                  isSale: true),
                      icon: const Icon(Icons.point_of_sale),
                      label: const Text('Nouvelle vente'),
                    ),
                  if (!widget.simplified && !widget.maquisMode) ...[
                    IconButton(
                      tooltip: 'Nouveau devis',
                      onPressed: data.products.isEmpty
                          ? null
                          : () => _newDocument(context, sales, data, reload,
                              isSale: false),
                      icon: const Icon(Icons.request_quote_outlined),
                    ),
                    IconButton(
                      tooltip: 'Nouveau client',
                      onPressed: () => _newCustomer(
                          context, sales, data.currencyCode, reload),
                      icon: const Icon(Icons.person_add_outlined),
                    ),
                  ],
                ],
              );
              if (compact) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [search, const SizedBox(height: 8), actions],
                );
              }
              return Row(
                children: [
                  Expanded(child: search),
                  const SizedBox(width: 8),
                  actions,
                ],
              );
            }),
          ),
          if (categories.isNotEmpty)
            SizedBox(
              height: 52,
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                scrollDirection: Axis.horizontal,
                children: [
                  ChoiceChip(
                    label: const Text('Toutes'),
                    selected: _category == null && !_lowStockOnly,
                    onSelected: (_) => setState(() {
                      _category = null;
                      _lowStockOnly = false;
                    }),
                  ),
                  if (widget.maquisMode) ...[
                    const SizedBox(width: 8),
                    ChoiceChip(
                      avatar: const Icon(Icons.warning_amber_outlined, size: 18),
                      label: const Text('Stock faible'),
                      selected: _lowStockOnly,
                      onSelected: (selected) =>
                          setState(() => _lowStockOnly = selected),
                    ),
                  ],
                  for (final category in categories) ...[
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: Text(category),
                      selected: _category == category,
                      onSelected: (_) => setState(() => _category = category),
                    ),
                  ],
                ],
              ),
            ),
          Expanded(
            child: products.isEmpty
                ? const Center(child: Text('Aucun produit trouvé.'))
                : GridView.builder(
                    padding: const EdgeInsets.all(16),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: desktop
                          ? constraints.maxWidth >= 1200
                              ? 4
                              : constraints.maxWidth >= 950
                                  ? 3
                                  : 2
                          : 2,
                      childAspectRatio: desktop ? 1.12 : 0.88,
                      crossAxisSpacing: 12,
                      mainAxisSpacing: 12,
                    ),
                    itemCount: products.length,
                    itemBuilder: (context, index) =>
                        _productCard(products[index], data, reload),
                  ),
          ),
        ],
      );

      final cart = _cartPanel(context, sales, data, reload, cartTotal);
      if (desktop) {
        return Row(
          children: [
            Expanded(child: catalog),
            const VerticalDivider(width: 1),
            SizedBox(width: 350, child: cart),
          ],
        );
      }
      return Stack(
        children: [
          catalog,
          if (_cart.isNotEmpty)
            Positioned(
              left: 12,
              right: 12,
              bottom: 12,
              child: SafeArea(
                top: false,
                child: FilledButton.icon(
                  onPressed: () =>
                      _showMobileCart(context, sales, data, reload, cartTotal),
                  icon: const Icon(Icons.shopping_basket_outlined),
                  label: Text(
                      'Panier · ${_cart.values.fold<int>(0, (a, b) => a + b.quantity)} · ${formatAmount(cartTotal)} ${data.currencyCode}'),
                ),
              ),
            ),
        ],
      );
    });
  }

  Widget _productCard(Product product, _SalesView data, VoidCallback reload) {
    final available = data.availableByProduct[product.id];
    final cartEntries = _cart.values
        .where((entry) => entry.productId == product.id)
        .toList();
    final cartSummary = cartEntries.map((entry) {
      final unitName = (data.conversions[product.id] ?? const <ProductUnit>[])
              .where((unit) => unit.id == entry.unitId)
              .firstOrNull
              ?.name ??
          product.unit;
      return '${entry.quantity} $unitName';
    }).join(' · ');
    final isOut = available != null && available <= 0;
    final low =
        available != null && available > 0 && available <= product.minStock;
    final color = isOut
        ? const Color(0xFFDC2626)
        : low
            ? const Color(0xFFF59E0B)
            : const Color(0xFF16A34A);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _addToCart(product),
        child: Padding(
          padding: const EdgeInsets.all(9),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Tooltip(
                message: 'Toucher l’image pour saisir la quantité et l’unité',
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => _enterProductQuantity(product, data, reload: reload),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: product.imageBytes == null
                        ? Container(
                            width: double.infinity,
                            height: 68,
                            color: Theme.of(context)
                                .colorScheme
                                .secondaryContainer,
                            alignment: Alignment.center,
                            child: Icon(
                                widget.maquisMode
                                    ? Icons.restaurant_outlined
                                    : Icons.local_drink_outlined,
                                size: 24),
                          )
                        : Image.memory(
                            product.imageBytes!,
                            width: double.infinity,
                            height: 68,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => Container(
                              width: double.infinity,
                              height: 68,
                              color: Theme.of(context)
                                  .colorScheme
                                  .secondaryContainer,
                              alignment: Alignment.center,
                              child: Icon(widget.maquisMode
                                  ? Icons.restaurant_outlined
                                  : Icons.broken_image_outlined),
                            ),
                          ),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Row(children: [
                Expanded(
                  child: Text(product.categoryName ?? 'Produit',
                      style: Theme.of(context).textTheme.labelSmall,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                ),
                if (available != null)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: .12),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      isOut ? 'Rupture' : '${quantityText(available)} en stock',
                      style: TextStyle(
                          color: color,
                          fontSize: 11,
                          fontWeight: FontWeight.w700),
                    ),
                  ),
              ]),
              const SizedBox(height: 6),
              Text(product.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      )),
              const SizedBox(height: 4),
              Text(product.sku,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 5),
              Row(children: [
                Expanded(
                  child: Text(
                    '${formatAmount(amountInMinorUnits(product.salePrice))} '
                    '${data.currencyCode} / ${product.unit}',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          color: Theme.of(context).colorScheme.primary,
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                ),
                if (cartEntries.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(right: 5),
                    child: Text('$cartSummary au panier',
                        style: Theme.of(context).textTheme.labelSmall),
                  ),
                IconButton(
                  tooltip: 'Saisir une quantité',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _enterProductQuantity(product, data, reload: reload),
                  icon: const Icon(Icons.edit_note),
                ),
                Icon(Icons.add_circle,
                    color: Theme.of(context).colorScheme.primary),
              ]),
            ],
          ),
        ),
      ),
    );
  }

  Widget _cartPanel(BuildContext context, SalesRepository sales,
      _SalesView data, VoidCallback reload, int total,
      {bool inSheet = false}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Row(children: [
            const Icon(Icons.shopping_basket_outlined),
            const SizedBox(width: 8),
            Expanded(
                child: Text('Panier',
                    style: Theme.of(context).textTheme.titleLarge)),
            Text('${_cart.values.fold<int>(0, (a, b) => a + b.quantity)} article(s)'),
            if (_cart.isNotEmpty)
              IconButton(
                tooltip: 'Vider le panier',
                onPressed: () async {
                  final clear = await showDialog<bool>(
                    context: context,
                    builder: (dialog) => AlertDialog(
                      title: const Text('Vider le panier ?'),
                      content: const Text(
                          'Tous les produits ajoutés seront retirés.'),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(dialog, false),
                          child: const Text('Garder le panier'),
                        ),
                        FilledButton(
                          onPressed: () => Navigator.pop(dialog, true),
                          child: const Text('Vider'),
                        ),
                      ],
                    ),
                  );
                  if (clear == true && mounted) setState(_cart.clear);
                },
                icon: const Icon(Icons.delete_sweep_outlined),
              ),
          ]),
        ),
        if (widget.maquisMode && _activeServiceTable != null)
          ListTile(
            dense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 16),
            leading: const Icon(Icons.table_restaurant_outlined),
            title: Text('Addition · Table $_activeServiceTable'),
            subtitle: const Text(
                'Les prochains articles peuvent être ajoutés à cette table.'),
            trailing: IconButton(
              tooltip: 'Quitter cette table',
              onPressed: () => setState(() => _activeServiceTable = null),
              icon: const Icon(Icons.close),
            ),
          ),
        if (widget.maquisMode && _activeServiceTable == null && data.customers.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: DropdownButtonFormField<String>(
              initialValue: _quickCustomerId ?? '',
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Client (facultatif)', isDense: true),
              items: [
                const DropdownMenuItem(value: '', child: Text('Client de passage')),
                for (final customer in data.customers.entries)
                  DropdownMenuItem(value: customer.key, child: Text(customer.value, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (value) => setState(() => _quickCustomerId = value == null || value.isEmpty ? null : value),
            ),
          ),
        const Divider(height: 1),
        Expanded(
          child: _cart.isEmpty
              ? Center(
                  child: Text(widget.maquisMode
                      ? 'Touchez un plat ou une boisson pour l’ajouter.'
                      : 'Touchez un produit pour l’ajouter.'))
              : ListView(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  children: [
                    for (final entry in _cart.entries)
                      if (data.products[entry.value.productId]
                          case final product?)
                        ListTile(
                          title: Text(product.name,
                              maxLines: 1, overflow: TextOverflow.ellipsis),
                          onTap: () => _enterProductQuantity(
                              product, data,
                              currentEntryKey: entry.key,
                              reload: reload),
                          subtitle: Text(() {
                            final unit = (data.conversions[entry.value.productId] ??
                                    const <ProductUnit>[])
                                .where((unit) => unit.id == entry.value.unitId)
                                .firstOrNull;
                            final factor = unit?.stockFactor ?? 1;
                            final deposit = unit?.consignmentMinor ?? product.consignmentMinor;
                            final depositTotal = deposit * entry.value.quantity;
                            return '${entry.value.quantity} ${unit?.name ?? product.unit} · ${formatAmount(amountInMinorUnits(product.salePrice * factor * entry.value.quantity))} ${data.currencyCode}${depositTotal > 0 ? ' · Consigne ${formatAmount(depositTotal)} ${data.currencyCode}' : ''}';
                          }()),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: 'Diminuer la quantité',
                                onPressed: () => _changeQuantity(entry.key, -1),
                                icon: const Icon(Icons.remove_circle_outline),
                              ),
                              Text('${entry.value.quantity}'),
                              IconButton(
                                tooltip: 'Augmenter la quantité',
                                onPressed: () => _changeQuantity(entry.key, 1),
                                icon: const Icon(Icons.add_circle_outline),
                              ),
                              IconButton(
                                tooltip: 'Retirer du panier',
                                onPressed: () =>
                                    setState(() => _cart.remove(entry.key)),
                                icon: const Icon(Icons.delete_outline),
                              ),
                            ],
                          ),
                        ),
                  ],
                ),
        ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                const Expanded(child: Text('Total estimé')),
                Text('${formatAmount(total)} ${data.currencyCode}',
                    style: Theme.of(context).textTheme.titleLarge),
              ]),
              const SizedBox(height: 12),
              if (widget.maquisMode)
                OutlinedButton.icon(
                  onPressed: _cart.isEmpty
                      ? null
                      : () => _saveMaquisTableOrder(
                          context, sales, data, reload),
                  icon: const Icon(Icons.table_restaurant_outlined),
                  label: Text(_activeServiceTable == null
                      ? 'Garder sur une table'
                      : 'Ajouter à la table $_activeServiceTable'),
                ),
              if (widget.maquisMode) const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: (_cart.isEmpty && _activeServiceTable == null) ||
                        data.locations.isEmpty
                    ? null
                    : () async {
                        final saved = widget.maquisMode
                            ? await _checkoutMaquisSale(
                                context, sales, data, reload)
                            : await _newDocument(
                                context, sales, data, reload,
                                isSale: true,
                                initialCart:
                                    Map<String, _QuickCartEntry>.of(_cart));
                        if (saved && inSheet && context.mounted) {
                          Navigator.of(context).pop();
                        }
                      },
                icon: const Icon(Icons.arrow_forward),
                label: Text(widget.maquisMode
                    ? _activeServiceTable == null
                        ? 'Encaisser et terminer'
                        : 'Encaisser la table $_activeServiceTable'
                    : 'Continuer la vente'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _showMobileCart(BuildContext context, SalesRepository sales,
      _SalesView data, VoidCallback reload, int total) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheet) => SizedBox(
        height: MediaQuery.sizeOf(sheet).height * .78,
        child: _cartPanel(sheet, sales, data, reload, total, inSheet: true),
      ),
    );
  }

  Future<void> _saveMaquisTableOrder(BuildContext context,
      SalesRepository sales, _SalesView data, VoidCallback reload) async {
    var table = _activeServiceTable ?? '';
    if (table.isEmpty) {
      late final List<DatabaseRow> currentDrafts;
      try {
        currentDrafts =
            await sales.listDocuments(type: 'SALE', status: 'DRAFT');
      } catch (error) {
        if (context.mounted) workflowError(context, error);
        return;
      }
      final openTableNames = <String>{
        for (final doc in currentDrafts)
          if ((doc['service_table'] as String?)?.trim().isNotEmpty == true)
            (doc['service_table'] as String).trim(),
      }.toList()
        ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      final controller = TextEditingController();
      var selectedTable = '';
      final entered = await showDialog<String>(
        context: context,
        builder: (dialog) => StatefulBuilder(
          builder: (dialog, refresh) => AlertDialog(
            title: const Text('Ouvrir une addition'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: selectedTable,
                  decoration:
                      const InputDecoration(labelText: 'Table en cours'),
                  items: [
                    const DropdownMenuItem(
                        value: '', child: Text('Nouvelle table')),
                    for (final name in openTableNames)
                      DropdownMenuItem(value: name, child: Text(name)),
                  ],
                  onChanged: (value) =>
                      refresh(() => selectedTable = value ?? ''),
                ),
                if (selectedTable.isEmpty) ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: controller,
                    autofocus: true,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(
                      labelText: 'Nom ou numéro de table',
                    ),
                  ),
                ],
              ],
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(dialog),
                  child: const Text('Annuler')),
              FilledButton(
                onPressed: () {
                  final value = selectedTable.isEmpty
                      ? controller.text.trim()
                      : selectedTable;
                  if (value.isNotEmpty) Navigator.pop(dialog, value);
                },
                child: const Text('Continuer'),
              ),
            ],
          ),
        ),
      );
      controller.dispose();
      if (entered == null || !context.mounted) return;
      table = entered;
    }
    try {
      final locationId = data.locations.keys.firstOrNull;
      if (locationId == null) {
        throw StateError(
            'Configure un emplacement avant de prendre une commande.');
      }
      final lines = [
        for (final entry in _cart.values)
          if (data.products[entry.productId] case final product?)
            SaleLineInput(
              productId: entry.productId,
              quantity: entry.quantity.toDouble(),
              unitPrice: product.salePrice *
                  ((data.conversions[entry.productId] ?? const <ProductUnit>[])
                          .where((unit) => unit.id == entry.unitId)
                          .firstOrNull
                          ?.stockFactor ??
                      1),
              conversionId: entry.unitId,
            ),
      ];
      if (lines.isEmpty) throw StateError('Ajoute un produit au panier.');
      final drafts = await sales.listDocuments(type: 'SALE', status: 'DRAFT');
      final existing = drafts
          .where((doc) =>
              (doc['service_table'] as String?)?.toLowerCase() ==
              table.toLowerCase())
          .firstOrNull;
      if (existing == null) {
        await sales.createDocument(
          type: 'SALE',
          locationId: locationId,
          tariff: SaleTariff.retail,
          paymentMode: 'CASH',
          customerId: _quickCustomerId,
          serviceTable: table,
          lines: lines,
        );
      } else {
        await sales.appendLinesToDraft(
          documentId: existing['id'] as String,
          lines: lines,
          actor: SessionScope.of(context),
        );
      }
      if (!mounted) return;
      setState(() {
        _activeServiceTable = table;
        _cart.clear();
        _quickCustomerId = null;
      });
      reload();
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Addition enregistrée · Table $table')));
    } catch (error) {
      if (context.mounted) workflowError(context, error);
    }
  }

  Future<bool> _checkoutMaquisSale(BuildContext context,
      SalesRepository sales, _SalesView data, VoidCallback reload) async {
    if (_activeServiceTable != null) {
      return _checkoutMaquisTable(context, sales, data, reload,
          _activeServiceTable!);
    }
    String? directDraftId;
    try {
      final session = SessionScope.of(context);
      final locationId = data.locations.keys.firstOrNull;
      if (locationId == null) {
        throw StateError('Configure un emplacement avant de vendre.');
      }
      final lines = [
        for (final entry in _cart.values)
          if (data.products[entry.productId] case final product?)
            SaleLineInput(
              productId: entry.productId,
              quantity: entry.quantity.toDouble(),
              unitPrice: product.salePrice *
                  ((data.conversions[entry.productId] ?? const <ProductUnit>[])
                          .where((unit) => unit.id == entry.unitId)
                          .firstOrNull
                          ?.stockFactor ??
                      1),
              conversionId: entry.unitId,
            ),
      ];
      if (lines.isEmpty) throw StateError('Ajoute un produit au panier.');
      final id = await sales.createDocument(
        type: 'SALE',
        locationId: locationId,
        tariff: SaleTariff.retail,
        paymentMode: 'CASH',
        customerId: _quickCustomerId,
        lines: lines,
      );
      directDraftId = id;
      final documents = await sales.listDocuments();
      final document = documents.where((row) => row['id'] == id).firstOrNull;
      if (document == null) {
        throw StateError('La vente créée ne peut pas être relue.');
      }
      final bool saved;
      if (session == null) {
        await sales.validateSale(id);
        saved = true;
      } else {
        saved = await PosDialogs(PosRepository(session),
                simplified: false, directCheckout: true)
            .checkout(context, document);
      }
      if (!saved || !context.mounted) {
        await sales.discardDirectSaleDraft(id, actor: session);
        directDraftId = null;
        if (context.mounted) reload();
        return false;
      }
      directDraftId = null;
      setState(() {
        _cart.clear();
        _quickCustomerId = null;
      });
      reload();
      if (session != null && session.can('documents.issue')) {
        final canReceipt = session.can('cash.manage');
        final documentKind = await showDialog<CommercialDocumentKind>(
          context: context,
          builder: (dialog) => AlertDialog(
            title: const Text('Vente enregistrée'),
            content: Text('Vente ${document['document_number']} encaissée.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: const Text('Terminer'),
              ),
              if (canReceipt)
                OutlinedButton.icon(
                  onPressed: () => Navigator.pop(
                      dialog, CommercialDocumentKind.receipt),
                  icon: const Icon(Icons.receipt_outlined),
                  label: const Text('Reçu de paiement'),
                ),
              FilledButton.icon(
                onPressed: () => Navigator.pop(
                    dialog, CommercialDocumentKind.invoice),
                icon: const Icon(Icons.receipt_long_outlined),
                label: const Text('Facture'),
              ),
            ],
          ),
        );
        if (documentKind != null && context.mounted) {
          await openCommercialDocument(context, session, documentKind, id);
        }
      }
      return true;
    } catch (error) {
      final draftId = directDraftId;
      if (draftId != null) {
        try {
          await sales.discardDirectSaleDraft(
            draftId,
            actor: context.mounted ? SessionScope.of(context) : null,
          );
        } catch (_) {
          // Keep the original checkout error visible if draft cleanup fails.
        }
      }
      if (context.mounted) workflowError(context, error);
      return false;
    }
  }

  Future<bool> _checkoutMaquisTable(BuildContext context,
      SalesRepository sales, _SalesView data, VoidCallback reload, String table) async {
    try {
      final drafts = await sales.listDocuments(type: 'SALE', status: 'DRAFT');
      final document = drafts
          .where((row) =>
              (row['service_table'] as String?)?.toLowerCase() ==
              table.toLowerCase())
          .firstOrNull;
      if (document == null) {
        setState(() => _activeServiceTable = null);
        throw StateError('Aucune addition ouverte pour la table $table.');
      }
      var activeDocument = document;
      if (_cart.isNotEmpty) {
        final lines = [
          for (final entry in _cart.values)
            if (data.products[entry.productId] case final product?)
              SaleLineInput(
                productId: entry.productId,
                quantity: entry.quantity.toDouble(),
                unitPrice: product.salePrice *
                    ((data.conversions[entry.productId] ??
                                const <ProductUnit>[])
                            .where((unit) => unit.id == entry.unitId)
                            .firstOrNull
                            ?.stockFactor ??
                        1),
                conversionId: entry.unitId,
              ),
        ];
        await sales.appendLinesToDraft(
          documentId: activeDocument['id'] as String,
          lines: lines,
          actor: SessionScope.of(context),
        );
        setState(_cart.clear);
        reload();
        final updatedDocument =
            (await sales.listDocuments(type: 'SALE', status: 'DRAFT'))
            .where((row) => row['id'] == activeDocument['id'])
            .firstOrNull;
        if (updatedDocument == null) {
          throw StateError('Impossible de relire l’addition mise à jour.');
        }
        activeDocument = updatedDocument;
      }
      final session = SessionScope.of(context);
      final bool saved;
      if (session == null) {
        await sales.validateSale(activeDocument['id'] as String);
        saved = true;
      } else {
        saved = await PosDialogs(PosRepository(session),
                simplified: false, directCheckout: true)
            .checkout(context, activeDocument);
      }
      if (!saved || !context.mounted) return false;
      setState(() {
        _activeServiceTable = null;
        _quickCustomerId = null;
      });
      reload();
      if (session != null && session.can('documents.issue')) {
        final canReceipt = session.can('cash.manage');
        final documentKind = await showDialog<CommercialDocumentKind>(
          context: context,
          builder: (dialog) => AlertDialog(
            title: const Text('Addition réglée'),
            content: Text('Table $table · ${activeDocument['document_number']}'),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(dialog),
                  child: const Text('Terminer')),
              if (canReceipt)
                OutlinedButton.icon(
                  onPressed: () => Navigator.pop(
                      dialog, CommercialDocumentKind.receipt),
                  icon: const Icon(Icons.receipt_outlined),
                  label: const Text('Reçu de paiement'),
                ),
              FilledButton.icon(
                onPressed: () => Navigator.pop(
                    dialog, CommercialDocumentKind.invoice),
                icon: const Icon(Icons.receipt_long_outlined),
                label: const Text('Facture'),
              ),
            ],
          ),
        );
        if (documentKind != null && context.mounted) {
          await openCommercialDocument(context, session, documentKind,
              activeDocument['id'] as String);
        }
      }
      return true;
    } catch (error) {
      if (context.mounted) workflowError(context, error);
      return false;
    }
  }

  Widget _historyWorkspace(BuildContext context, SalesRepository sales,
      _SalesView data, VoidCallback reload) {
    final documents = data.documents
        .where((doc) => !widget.simplified || doc['document_type'] == 'SALE')
        .toList();
    final openTables = widget.maquisMode
        ? documents
            .where((doc) =>
                doc['status'] == 'DRAFT' &&
                (doc['service_table'] as String?)?.isNotEmpty == true)
            .toList()
        : <DatabaseRow>[];
    openTables.sort((a, b) => (b['updated_at'] as String)
        .compareTo(a['updated_at'] as String));
    final history = widget.maquisMode
        ? documents.where((doc) => !openTables.contains(doc)).toList()
        : documents;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Wrap(spacing: 8, runSpacing: 8, children: [
          if (!widget.simplified && !widget.maquisMode)
            workflowAction(
                'Nouveau devis',
                Icons.request_quote_outlined,
                data.products.isEmpty
                    ? null
                    : () => _newDocument(context, sales, data, reload,
                        isSale: false)),
          workflowAction('Nouveau client', Icons.person_add_outlined,
              () => _newCustomer(context, sales, data.currencyCode, reload)),
        ]),
        const SizedBox(height: 12),
        if (openTables.isNotEmpty) ...[
          Text('Tables ouvertes',
              style: Theme.of(context).textTheme.titleMedium),
          for (final doc in openTables)
            Card(
              child: ListTile(
                leading: const Icon(Icons.table_restaurant_outlined),
                title: Text('Table ${doc['service_table']}'),
                subtitle: Text([
                  doc['document_number'],
                  _documentStatus(doc),
                  doc['customer_name'],
                  doc['location_name'],
                ].whereType<String>().join(' · ')),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('${formatAmount(amountInMinorUnits(doc['grand_total'] as num))} ${data.currencyCode}'),
                    IconButton(
                      tooltip: 'Encaisser cette table',
                      onPressed: _cart.isNotEmpty
                          ? null
                          : () => _checkoutMaquisTable(
                              context,
                              sales,
                              data,
                              reload,
                              doc['service_table'] as String),
                      icon: const Icon(Icons.payments_outlined),
                    ),
                  ],
                ),
                onTap: () => _openDocument(context, sales, doc, data, reload),
              ),
            ),
          const Divider(),
        ],
        if (widget.maquisMode && history.isNotEmpty)
          Text('Ventes terminées',
              style: Theme.of(context).textTheme.titleMedium),
        if (documents.isEmpty)
          ListTile(
              leading: const Icon(Icons.receipt_long_outlined),
              title: Text(widget.simplified
                  ? 'Aucune vente enregistrée.'
                  : 'Aucun devis ni vente.')),
        for (final doc in history)
          Card(
            child: ListTile(
              title: Text(doc['document_number'] as String),
              subtitle: Text([
                doc['document_type'] == 'SALE' ? 'Vente' : 'Devis',
                _documentStatus(doc),
                if (doc['service_table'] case final String table)
                  'Table $table',
                if (doc['stock_reserved'] == 1) 'Stock réservé',
                if (!widget.simplified)
                  SaleTariff.fromCode(doc['pricing_tier'])?.label,
                doc['customer_name'] ?? 'Client de passage',
                doc['location_name'],
              ].whereType<String>().join(' · ')),
              trailing: Text(
                  '${formatAmount(amountInMinorUnits(doc['grand_total'] as num))} ${data.currencyCode}'),
              onTap: () => _openDocument(context, sales, doc, data, reload),
            ),
          ),
        const Divider(),
        Text('Clients', style: Theme.of(context).textTheme.titleMedium),
        if (data.customers.isEmpty)
          const ListTile(title: Text('Aucun client enregistré.')),
        for (final customer in data.customers.values)
          ListTile(title: Text(customer)),
      ],
    );
  }

  String _status(Object? status) => switch (status) {
        'DRAFT' => 'Brouillon',
        'VALIDATED' => 'Validée',
        'CONVERTED' => 'Converti',
        'CANCELLED' => 'Annulé',
        _ => status.toString(),
      };

  String _documentStatus(DatabaseRow doc) {
    if (doc['document_type'] == 'SALE' &&
        doc['status'] == 'DRAFT' &&
        (doc['service_table'] as String?)?.isNotEmpty == true) {
      return 'Addition ouverte';
    }
    return switch (doc['credit_state']) {
      'PENDING' => 'Crédit en attente',
      'SYNCED' => 'Crédit confirmé par l’hôte',
      'REVIEW' => 'Crédit à vérifier',
      _ => _status(doc['status']),
    };
  }

  Future<void> _newCustomer(
      BuildContext context, SalesRepository sales, String currencyCode,
      VoidCallback reload) async {
    var code = '', name = '', phone = '', email = '', type = 'INDIVIDUAL';
    var credit = 0;
    final actor = SessionScope.of(context);
    final saved = await workflowForm(context, 'Nouveau client', [
      const Text(
          'Ces informations servent à gérer les ventes, factures et crédits du magasin. Le commerçant est responsable d’informer le client de ses droits; ne saisis pas de données sensibles.'),
      workflowText('Code client', (value) => code = value, required: true),
      workflowText('Nom du client', (value) => name = value, required: true),
      workflowSelect('Type de client', _customerTypes, (value) => type = value!,
          initial: type),
      workflowText('Téléphone', (value) => phone = value),
      workflowText('Adresse e-mail', (value) => email = value),
      workflowMoney('Plafond de crédit en $currencyCode', (value) => credit = value,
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

  Future<bool> _newDocument(BuildContext context, SalesRepository sales,
      _SalesView data, VoidCallback reload,
      {required bool isSale, Map<String, _QuickCartEntry>? initialCart}) async {
    var notes = '';
    String? customer;
    final sale = _SaleSettings(data.locations);
    final lines = initialCart != null && initialCart.isNotEmpty
        ? [
            for (final entry in initialCart.entries)
                _SaleLine(entry.value.productId)
                ..quantity = entry.value.quantity.toDouble()
                ..unit =
                    (data.conversions[entry.value.productId] ??
                            const <ProductUnit>[])
                    .where((unit) => unit.id == entry.value.unitId)
                    .firstOrNull,
          ]
        : [
            _SaleLine(
                data.products.length == 1 ? data.products.keys.single : null)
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
                    initial: line.quantity.toString(), positive: true)),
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
      const Text('Le numéro sera généré automatiquement.'),
      workflowSelect('Client', data.customers, (value) => customer = value,
          emptyLabel: 'Client de passage'),
      if (isSale) ...sale.fields(),
      StatefulBuilder(
        builder: (context, setLines) => Column(
          spacing: 8,
          children: [
            if (!widget.simplified)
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
    if (saved) {
      if (initialCart != null && mounted) setState(_cart.clear);
      DefaultTabController.maybeOf(context)?.animateTo(1);
      widget.onTabChanged?.call(1);
      reload();
    }
    return saved;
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
      final consignments = pos == null || doc['status'] != 'VALIDATED'
          ? <DatabaseRow>[]
          : await pos.consignments(id);
      final consignmentReturns = pos == null || doc['status'] != 'VALIDATED'
          ? <DatabaseRow>[]
          : await pos.consignmentReturns(id);
      if (!context.mounted) return;
      final isSale = doc['document_type'] == 'SALE';
      final serviceTable = doc['service_table'] as String?;
      final hasReservation = doc['stock_reserved'] == 1;
      final canAct = doc['status'] == 'DRAFT' &&
          doc['credit_state'] == null &&
          (session?.can('sales.create') ?? true) &&
          (isSale || data.locations.isNotEmpty);
      final canRemoveTableLines = canAct && serviceTable.isNotEmpty;
      final otherOpenTables = data.documents
          .where((row) =>
              row['id'] != id &&
              row['document_type'] == 'SALE' &&
              row['status'] == 'DRAFT' &&
              (row['service_table'] as String?)?.isNotEmpty == true)
          .toList();
      final canReturn = isSale &&
          doc['status'] == 'VALIDATED' &&
          lines.isNotEmpty &&
          (session?.can('sales.return') ?? false);
      final canReturnConsignment = canReturn &&
          ((session?.can('cash.manage') ?? false) ||
              doc['customer_id'] != null) &&
          consignments.any((row) => (row['units_sold'] as num) > (row['units_returned'] as num));
      final canIssue = isSale &&
          doc['status'] == 'VALIDATED' &&
          session != null &&
          session.can('documents.issue');
      final canReceipt = canIssue && (session?.can('cash.manage') ?? false);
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
                      if (serviceTable?.isNotEmpty == true)
                        'Table $serviceTable',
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
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text('${formatAmount(amountInMinorUnits(line['line_total'] as num))} ${data.currencyCode}'),
                            if (canRemoveTableLines)
                              IconButton(
                                tooltip: 'Retirer de l’addition',
                                onPressed: () => Navigator.pop(
                                    dialog, 'REMOVE_LINE:${line['id']}'),
                                icon: const Icon(Icons.close),
                              ),
                          ],
                        ),
                      ),
                    Text(
                        "Total ${formatAmount(amountInMinorUnits(doc['grand_total'] as num))} ${data.currencyCode}"),
                    if ((doc['consignment_total'] as num? ?? 0) > 0)
                      Text('Dont consignes : ${formatAmount(amountInMinorUnits(doc['consignment_total'] as num))} ${data.currencyCode}'),
                    for (final item in consignments)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text('Consigne · ${item['product_name']} · ${item['unit_name']}'),
                        subtitle: Text('Rendus ${quantityText(item['units_returned'] as num)} / ${quantityText(item['units_sold'] as num)}'),
                        trailing: Text('${formatAmount(item['amount_minor'] as int)} ${data.currencyCode}'),
                      ),
                    if (consignmentReturns.isNotEmpty) ...[
                      const Divider(),
                      Text('Historique des retours de consigne',
                          style: Theme.of(dialog).textTheme.titleSmall),
                      for (final returned in consignmentReturns)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                              '${returned['product_name']} · ${returned['unit_name']} · ${quantityText(returned['quantity'] as num)} rendu(s)'),
                          subtitle: Text(
                              '${switch (returned['settlement']) { 'cash' => 'Remboursé en argent', 'account' => 'Porté au compte client', 'writeoff' => 'Déduit du solde', _ => 'Retour' }} · ${returned['reason']}${canIssue && canReturn ? ' · Ouvrir le reçu' : ''}'),
                          onTap: canIssue && canReturn
                              ? () => openCommercialDocument(
                                  dialog,
                                  session,
                                  CommercialDocumentKind.consignmentReturn,
                                  returned['id'] as String)
                              : null,
                          trailing: Text('${formatAmount(returned['amount_minor'] as int)} ${data.currencyCode}'),
                        ),
                    ],
                    if (canAct && serviceTable?.isNotEmpty == true) ...[
                      const Divider(),
                      Text('Gestion de la table',
                          style: Theme.of(dialog).textTheme.titleSmall),
                      workflowAction(
                          'Ajouter à l’addition',
                          Icons.add_shopping_cart_outlined,
                          () => Navigator.pop(dialog, 'ADD_TO_TABLE')),
                      workflowAction(
                          'Déplacer l’addition',
                          Icons.swap_horiz,
                          () => Navigator.pop(dialog, 'MOVE_TABLE')),
                      workflowAction(
                          'Associer un client',
                          Icons.person_outline,
                          () => Navigator.pop(dialog, 'SET_CUSTOMER')),
                      if (otherOpenTables.isNotEmpty)
                        workflowAction(
                            'Fusionner avec une autre table',
                            Icons.merge_type,
                            () => Navigator.pop(dialog, 'MERGE_TABLE')),
                      workflowAction(
                          'Annuler l’addition',
                          Icons.delete_outline,
                          () => Navigator.pop(dialog, 'CANCEL_TABLE')),
                    ],
                    if (canIssue)
                      workflowAction(
                        'Facture PDF',
                        Icons.picture_as_pdf_outlined,
                        () => openCommercialDocument(dialog, session,
                            CommercialDocumentKind.invoice, id),
                      ),
                    if (canReceipt)
                      workflowAction(
                        'Reçu de paiement',
                        Icons.receipt_outlined,
                        () => openCommercialDocument(dialog, session,
                            CommercialDocumentKind.receipt, id),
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
                        trailing: Text('${formatAmount(item['credit_minor'] as int)} ${data.currencyCode}'),
                      ),
                  ],
                ),
              )),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: const Text('Fermer')),
            if (isSale && canAct && !widget.simplified)
              OutlinedButton(
                onPressed: () => Navigator.pop(
                    dialog, hasReservation ? 'RELEASE' : 'RESERVE'),
                child: Text(
                    hasReservation ? 'Libérer le stock' : 'Réserver le stock'),
              ),
            if (canAct)
              FilledButton(
                  onPressed: () => Navigator.pop(dialog, 'VALIDATE'),
                  child: Text(isSale
                      ? serviceTable?.isNotEmpty == true
                          ? 'Encaisser et fermer la table'
                          : 'Valider la vente'
                      : 'Convertir en vente')),
            if (canReturn)
              FilledButton.tonal(
                  onPressed: () => Navigator.pop(dialog, 'RETURN'),
                  child: const Text('Retour client')),
            if (canReturnConsignment)
              FilledButton.tonal(
                  onPressed: () => Navigator.pop(dialog, 'RETURN_CONSIGNMENT'),
                  child: const Text('Rendre une consigne')),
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
        if (await PosDialogs(pos, simplified: widget.simplified)
            .customerReturn(context, doc, lines)) reload();
        return;
      }
      if (act == 'RETURN_CONSIGNMENT' && pos != null) {
        if (await PosDialogs(pos, simplified: widget.simplified)
            .consignmentReturn(context, doc, consignments)) reload();
        return;
      }
      if (act.startsWith('REMOVE_LINE:') && canRemoveTableLines) {
        final lineId = act.substring('REMOVE_LINE:'.length);
        var orderRemoved = false;
        final removed = await workflowForm(
          context,
          'Retirer cet article ?',
          [const Text('La quantité et le total de l’addition seront recalculés.')],
          () async {
            orderRemoved = await sales.removeOpenTableLine(
                documentId: id, lineId: lineId, actor: session);
          },
          submitLabel: 'Retirer',
        );
        if (removed) {
          if (orderRemoved &&
              _activeServiceTable?.toLowerCase() ==
                  serviceTable?.toLowerCase()) {
            setState(() => _activeServiceTable = null);
          }
          reload();
        }
        return;
      }
      if (act == 'ADD_TO_TABLE' && serviceTable != null) {
        setState(() => _activeServiceTable = serviceTable);
        DefaultTabController.maybeOf(context)?.animateTo(0);
        widget.onTabChanged?.call(0);
        return;
      }
      if (act == 'CANCEL_TABLE' && serviceTable != null) {
        final cancelled = await workflowForm(
          context,
          'Annuler l’addition de la table $serviceTable ?',
          [const Text('Les articles en attente seront retirés du panier de table.')],
          () => sales.discardOpenTableOrder(id, actor: session),
          submitLabel: 'Annuler l’addition',
        );
        if (cancelled) {
          if (_activeServiceTable?.toLowerCase() ==
              serviceTable.toLowerCase()) {
            setState(() => _activeServiceTable = null);
          }
          reload();
        }
        return;
      }
      if (act == 'MOVE_TABLE' && serviceTable != null) {
        var destination = serviceTable;
        final moved = await workflowForm(
          context,
          'Déplacer l’addition',
          [
            workflowText('Nouvelle table', (value) => destination = value,
                initial: serviceTable, required: true),
          ],
          () => sales.moveOpenTableOrder(
              documentId: id,
              serviceTable: destination,
              actor: session),
          submitLabel: 'Déplacer',
        );
        if (moved) {
          if (_activeServiceTable?.toLowerCase() ==
              serviceTable.toLowerCase()) {
            setState(() => _activeServiceTable = destination.trim());
          }
          reload();
        }
        return;
      }
      if (act == 'SET_CUSTOMER' && serviceTable != null) {
        final currentCustomer = doc['customer_id'] as String?;
        var customerId = data.customers.containsKey(currentCustomer)
            ? currentCustomer
            : null;
        final changed = await workflowForm(
          context,
          'Client de l’addition',
          [
            workflowSelect(
              'Client',
              data.customers,
              (value) => customerId = value,
              initial: customerId,
              emptyLabel: 'Client de passage',
            ),
          ],
          () => sales.setOpenTableCustomer(
              documentId: id, customerId: customerId, actor: session),
          submitLabel: 'Enregistrer',
        );
        if (changed) reload();
        return;
      }
      if (act == 'MERGE_TABLE' && serviceTable != null) {
        final destinations = {
          for (final row in otherOpenTables)
            row['id'] as String: 'Table ${row['service_table']} · ${formatAmount(amountInMinorUnits(row['grand_total'] as num))} ${data.currencyCode}',
        };
        var destinationId = destinations.keys.first;
        final merged = await workflowForm(
          context,
          'Fusionner l’addition de la table $serviceTable',
          [
            const Text(
                'Les articles seront ajoutés à la table choisie, puis la table actuelle sera fermée.'),
            workflowSelect('Table de destination', destinations,
                (value) => destinationId = value!,
                initial: destinationId),
          ],
          () => sales.mergeOpenTableOrders(
              sourceDocumentId: id,
              targetDocumentId: destinationId,
              actor: session),
          submitLabel: 'Fusionner',
        );
        if (merged) {
          final destinationTable = otherOpenTables
              .where((row) => row['id'] == destinationId)
              .firstOrNull?['service_table'] as String?;
          if (_activeServiceTable?.toLowerCase() ==
              serviceTable.toLowerCase()) {
            setState(() => _activeServiceTable = destinationTable);
          }
          reload();
        }
        return;
      }
      if (isSale) {
        if (pos != null) {
          if (await PosDialogs(pos, simplified: widget.simplified)
              .checkout(context, doc)) {
            if (serviceTable != null &&
                _activeServiceTable?.toLowerCase() ==
                    serviceTable.toLowerCase()) {
              setState(() => _activeServiceTable = null);
            }
            reload();
          }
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
            submitLabel: 'Valider')) {
          if (serviceTable != null &&
              _activeServiceTable?.toLowerCase() ==
                  serviceTable.toLowerCase()) {
            setState(() => _activeServiceTable = null);
          }
          reload();
        }
        return;
      }
      final sale = _SaleSettings(data.locations);
      if (await workflowForm(context, 'Convertir en vente', [
        const Text('Le numéro de vente sera généré automatiquement.'),
        if (tariff != null) Text('Tarif du devis · ${tariff.label}'),
        ...sale.fields(includeChannel: tariff == null),
      ], () async {
        await sales.convertQuoteToSale(
            quoteId: id,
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

class _QuickCartEntry {
  const _QuickCartEntry(
      {required this.productId, required this.quantity, this.unitId});

  final String productId;
  final int quantity;
  final String? unitId;

  _QuickCartEntry copyWith({int? quantity}) =>
      _QuickCartEntry(
          productId: productId,
          quantity: quantity ?? this.quantity,
          unitId: unitId);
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
