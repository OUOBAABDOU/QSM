import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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
  Map<String, double> availableByProduct,
});

class SalesScreen extends StatefulWidget {
  const SalesScreen(
      {super.key,
      this.startSale = false,
      this.simplified = false,
      this.initialTabIndex = 0,
      this.onTabChanged});
  final bool startSale;
  final bool simplified;
  final int initialTabIndex;
  final ValueChanged<int>? onTabChanged;

  @override
  State<SalesScreen> createState() => _SalesScreenState();
}

class _SalesScreenState extends State<SalesScreen> {
  bool _started = false;
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  final Map<String, int> _cart = {};
  String? _category;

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
      title: widget.simplified ? 'Ventes' : 'Ventes, devis et point de vente',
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
        );
      },
      content: (context, data, reload) {
        if (widget.startSale &&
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
                          widget.simplified ? 'Historique' : 'Ventes et devis',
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
    setState(() => _cart.update(product.id, (quantity) => quantity + 1,
        ifAbsent: () => 1));
  }

  void _changeQuantity(String productId, int delta) {
    setState(() {
      final next = (_cart[productId] ?? 0) + delta;
      if (next <= 0) {
        _cart.remove(productId);
      } else {
        _cart[productId] = next;
      }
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
      return matchesQuery && matchesCategory;
    }).toList();
    final cartTotal = _cart.entries.fold<int>(0, (total, entry) {
      final product = data.products[entry.key];
      return total +
          amountInMinorUnits((product?.salePrice ?? 0) * entry.value);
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
                  hintText: 'Rechercher ou scanner un produit',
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
                  FilledButton.tonalIcon(
                    onPressed: data.products.isEmpty || data.locations.isEmpty
                        ? null
                        : () => _newDocument(context, sales, data, reload,
                            isSale: true),
                    icon: const Icon(Icons.point_of_sale),
                    label: const Text('Nouvelle vente'),
                  ),
                  if (!widget.simplified) ...[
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
                      onPressed: () => _newCustomer(context, sales, reload),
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
                    selected: _category == null,
                    onSelected: (_) => setState(() => _category = null),
                  ),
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
                      childAspectRatio: desktop ? 1.38 : 0.88,
                      crossAxisSpacing: 12,
                      mainAxisSpacing: 12,
                    ),
                    itemCount: products.length,
                    itemBuilder: (context, index) =>
                        _productCard(products[index], data),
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
                      'Panier · ${_cart.values.fold<int>(0, (a, b) => a + b)} · ${formatAmount(cartTotal)}'),
                ),
              ),
            ),
        ],
      );
    });
  }

  Widget _productCard(Product product, _SalesView data) {
    final available = data.availableByProduct[product.id];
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
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: product.imageBytes == null
                    ? Container(
                        width: double.infinity,
                        height: 48,
                        color: Theme.of(context).colorScheme.secondaryContainer,
                        alignment: Alignment.center,
                        child: const Icon(Icons.local_drink_outlined, size: 24),
                      )
                    : Image.memory(
                        product.imageBytes!,
                        width: double.infinity,
                        height: 48,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => Container(
                          width: double.infinity,
                          height: 48,
                          color:
                              Theme.of(context).colorScheme.secondaryContainer,
                          alignment: Alignment.center,
                          child: const Icon(Icons.broken_image_outlined),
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
                    '${formatAmount(amountInMinorUnits(product.salePrice))} XOF',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          color: Theme.of(context).colorScheme.primary,
                          fontWeight: FontWeight.w700,
                        ),
                  ),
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
            Text('${_cart.values.fold<int>(0, (a, b) => a + b)} article(s)'),
          ]),
        ),
        const Divider(height: 1),
        Expanded(
          child: _cart.isEmpty
              ? const Center(child: Text('Touchez un produit pour l’ajouter.'))
              : ListView(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  children: [
                    for (final entry in _cart.entries)
                      if (data.products[entry.key] case final product?)
                        ListTile(
                          title: Text(product.name,
                              maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: Text(
                              '${formatAmount(amountInMinorUnits(product.salePrice * entry.value))} XOF'),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: 'Diminuer la quantité',
                                onPressed: () => _changeQuantity(entry.key, -1),
                                icon: const Icon(Icons.remove_circle_outline),
                              ),
                              Text('${entry.value}'),
                              IconButton(
                                tooltip: 'Augmenter la quantité',
                                onPressed: () => _changeQuantity(entry.key, 1),
                                icon: const Icon(Icons.add_circle_outline),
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
                Text('${formatAmount(total)} XOF',
                    style: Theme.of(context).textTheme.titleLarge),
              ]),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: _cart.isEmpty || data.locations.isEmpty
                    ? null
                    : () async {
                        final quantities = Map<String, int>.of(_cart);
                        final saved = await _newDocument(
                            context, sales, data, reload,
                            isSale: true, initialCart: quantities);
                        if (saved && inSheet && context.mounted) {
                          Navigator.of(context).pop();
                        }
                      },
                icon: const Icon(Icons.arrow_forward),
                label: const Text('Continuer la vente'),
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

  Widget _historyWorkspace(BuildContext context, SalesRepository sales,
      _SalesView data, VoidCallback reload) {
    final documents = data.documents
        .where((doc) => !widget.simplified || doc['document_type'] == 'SALE')
        .toList();
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Wrap(spacing: 8, runSpacing: 8, children: [
          if (!widget.simplified)
            workflowAction(
                'Nouveau devis',
                Icons.request_quote_outlined,
                data.products.isEmpty
                    ? null
                    : () => _newDocument(context, sales, data, reload,
                        isSale: false)),
          workflowAction('Nouveau client', Icons.person_add_outlined,
              () => _newCustomer(context, sales, reload)),
        ]),
        const SizedBox(height: 12),
        if (documents.isEmpty)
          ListTile(
              leading: const Icon(Icons.receipt_long_outlined),
              title: Text(widget.simplified
                  ? 'Aucune vente enregistrée.'
                  : 'Aucun devis ni vente.')),
        for (final doc in documents)
          Card(
            child: ListTile(
              title: Text(doc['document_number'] as String),
              subtitle: Text([
                doc['document_type'] == 'SALE' ? 'Vente' : 'Devis',
                _documentStatus(doc),
                if (doc['stock_reserved'] == 1) 'Stock réservé',
                if (!widget.simplified)
                  SaleTariff.fromCode(doc['pricing_tier'])?.label,
                doc['customer_name'] ?? 'Client de passage',
                doc['location_name'],
              ].whereType<String>().join(' · ')),
              trailing: Text(
                  formatAmount(amountInMinorUnits(doc['grand_total'] as num))),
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
      const Text(
          'Ces informations servent à gérer les ventes, factures et crédits du magasin. Le commerçant est responsable d’informer le client de ses droits; ne saisis pas de données sensibles.'),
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

  Future<bool> _newDocument(BuildContext context, SalesRepository sales,
      _SalesView data, VoidCallback reload,
      {required bool isSale, Map<String, int>? initialCart}) async {
    var notes = '';
    String? customer;
    final sale = _SaleSettings(data.locations);
    final lines = initialCart != null && initialCart.isNotEmpty
        ? [
            for (final entry in initialCart.entries)
              _SaleLine(entry.key)..quantity = entry.value.toDouble(),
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
        if (await PosDialogs(pos, simplified: widget.simplified)
            .customerReturn(context, doc, lines)) reload();
        return;
      }
      if (isSale) {
        if (pos != null) {
          if (await PosDialogs(pos, simplified: widget.simplified)
              .checkout(context, doc)) reload();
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
