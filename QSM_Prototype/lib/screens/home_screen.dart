import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../data/local_backup_repository.dart';
import '../data/product_repository.dart';
import '../data/store_offline_migration.dart';
import '../imports/import_model.dart';
import '../models/product.dart';
import '../shared/widgets/adaptive_scaffold.dart';
import '../shared/widgets/qsm_confirmation_dialog.dart';
import '../widgets/barcode_scan_button.dart';
import '../widgets/product_form.dart';
import '../widgets/session_scope.dart';
import 'admin_screen.dart';
import 'advanced_stock_screen.dart';
import 'cash_screen.dart';
import 'contacts_screen.dart';
import 'deliveries_screen.dart';
import 'product_label_screen.dart';
import 'purchase_screen.dart';
import 'reports_screen.dart';
import 'sales_screen.dart';
import 'sites_screen.dart';
import 'stock_screen.dart';

typedef _HomeModule = ({
  QsmDestination destination,
  Widget screen,
  String permission,
  Future<void> Function()? onReturn,
});

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, this.onSignOut, this.onRestoreBackup});

  final Future<void> Function()? onSignOut;
  final Future<void> Function(PreparedLocalBackup)? onRestoreBackup;
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _repo = ProductRepository();
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  List<Product> _products = [];
  List<Map<String, Object?>> _categories = [];
  bool _loading = true;
  bool _catalogueRequested = false;
  bool _openingModule = false;
  bool _filterByBarcode = false;
  int _refreshId = 0;
  String? _error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_catalogueRequested &&
        (SessionScope.of(context)?.can('products.read') ?? true)) {
      _catalogueRequested = true;
      _refresh();
    }
  }

  @override
  void dispose() {
    _searchFocus.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _refresh({bool? filterByBarcode}) async {
    final refreshId = ++_refreshId;
    setState(() {
      _loading = true;
      _error = null;
      _filterByBarcode = filterByBarcode ?? _filterByBarcode;
    });
    try {
      final query = _search.text;
      final (products, categories) = await (
        _repo.list(search: query, barcode: _filterByBarcode ? query : null),
        _repo.categories(),
      ).wait;
      if (!mounted || refreshId != _refreshId) return;
      setState(() {
        _products = products;
        _categories = categories;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || refreshId != _refreshId) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _newProduct() async {
    final saved = await showDialog<bool>(
        context: context,
        builder: (_) =>
            ProductForm(repository: _repo, categories: _categories));
    if (saved == true) _refresh();
  }

  Future<void> _editProduct(Product product) async {
    final saved = await showDialog<bool>(
        context: context,
        builder: (_) => ProductForm(
            repository: _repo, categories: _categories, product: product));
    if (saved == true) _refresh();
  }

  Future<void> _labelProduct(Product product) async {
    final session = SessionScope.of(context);
    if (session == null) return;
    try {
      final code = await _repo.labelCode(product.id, session);
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => ProductLabelScreen(product: product, code: code),
      ));
      if (mounted) await _refresh();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<void> _addCategory() async {
    var draftName = '';
    final name = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
              title: const Text('Nouvelle catégorie'),
              content: TextField(
                autofocus: true,
                onChanged: (value) => draftName = value,
                onSubmitted: (value) => Navigator.pop(context, value),
                decoration:
                    const InputDecoration(labelText: 'Nom de la catégorie'),
              ),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Annuler')),
                FilledButton(
                    onPressed: () => Navigator.pop(context, draftName),
                    child: const Text('Ajouter'))
              ],
            ));
    if (!mounted || name == null || name.trim().isEmpty) return;
    try {
      await SessionScope.of(context)?.check('products.manage');
      await _repo.addCategory(name);
      if (mounted) await _refresh();
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Impossible d’ajouter : $e')));
    }
  }

  Future<void> _archive(Product product) async {
    final ok = await showQsmConfirmation(
      context,
      title: 'Archiver le produit ?',
      message: '« ${product.name} » sera retiré du catalogue actif.',
      confirmLabel: 'Archiver',
    );
    if (ok && mounted) {
      try {
        await SessionScope.of(context)?.check('products.manage');
        await _repo.archive(product.id);
        if (mounted) await _refresh();
      } catch (error) {
        if (mounted)
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    final narrow =
        MediaQuery.sizeOf(context).width < AdaptiveScaffold.railBreakpoint;
    bool can(String permission) => session?.can(permission) ?? true;
    final canReadProducts = can('products.read');
    final canManageProducts = canReadProducts && can('products.manage');
    final adminRights = [
      'users.manage',
      'roles.manage',
      'audit.read',
      'settings.manage',
      'backup.manage',
      manageImportsPermission,
      manageStoreSyncPermission,
    ];

    _HomeModule module(
      String id,
      String label,
      IconData icon,
      Widget screen,
      String permission, {
      Future<void> Function()? onReturn,
    }) =>
        (
          destination: QsmDestination(id: id, label: label, icon: icon),
          screen: screen,
          permission: permission,
          onReturn: onReturn,
        );

    final modules = [
      if (can('stock.read'))
        module('stock', 'Stocks', Icons.warehouse_outlined,
            StockScreen(session: session), 'stock.read'),
      if (can('sales.read'))
        module('sales', 'Ventes', Icons.point_of_sale, const SalesScreen(),
            'sales.read'),
      if (can('deliveries.manage'))
        module('deliveries', 'Livraisons', Icons.local_shipping_outlined,
            const DeliveriesScreen(), 'deliveries.manage'),
      if (can('cash.manage'))
        module('cash', 'Caisse', Icons.payments_outlined, const CashScreen(),
            'cash.manage'),
      if (can('purchases.manage'))
        module('purchases', 'Achats', Icons.shopping_cart_outlined,
            const PurchaseScreen(), 'purchases.manage'),
      if (can('sites.manage'))
        module('sites', 'Chantiers', Icons.construction_outlined,
            const SitesScreen(), 'sites.manage'),
      if (session != null && can('stock.read'))
        module('advanced-stock', 'Stocks avancés', Icons.inventory_outlined,
            AdvancedStockScreen(session: session), 'stock.read'),
      if (session != null && (can('contacts.manage') || can('customers.manage')))
        module('contacts', 'Contacts', Icons.contacts_outlined,
            ContactsScreen(session: session),
            can('contacts.manage') ? 'contacts.manage' : 'customers.manage'),
      if (session != null && can('reports.read'))
        module('reports', 'Rapports', Icons.bar_chart,
            ReportsScreen(session: session), 'reports.read'),
      if (session != null && adminRights.any(can))
        module(
          'admin',
          'Administration',
          Icons.admin_panel_settings_outlined,
          AdminScreen(
            session: session,
            onRestoreBackup: widget.onRestoreBackup,
          ),
          adminRights.firstWhere(can),
          onReturn: canReadProducts ? _refresh : null,
        ),
    ];

    Future<void> openModule(String id) async {
      if (_openingModule || id == 'home') return;
      final route =
          modules.where((module) => module.destination.id == id).firstOrNull;
      if (route == null) return;
      _openingModule = true;
      try {
        await session?.check(route.permission);
        if (!context.mounted) return;
        await Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => route.screen));
        if (context.mounted) await route.onReturn?.call();
      } catch (error) {
        if (context.mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(error.toString())));
        }
      } finally {
        _openingModule = false;
      }
    }

    return AdaptiveScaffold(
      destinations: [
        const QsmDestination(
          id: 'home',
          label: 'Accueil',
          icon: Icons.home_outlined,
          selectedIcon: Icons.home,
        ),
        for (final module in modules) module.destination,
      ],
      selectedDestinationId: 'home',
      onDestinationSelected: openModule,
      windowsShortcuts: {
        if (canReadProducts)
          const SingleActivator(LogicalKeyboardKey.keyK, control: true):
              _searchFocus.requestFocus,
      },
      title: Row(
        children: [
          Image.asset(
            'assets/branding/qsm_symbol.png',
            width: 36,
            height: 36,
            fit: BoxFit.contain,
            excludeFromSemantics: true,
          ),
          const SizedBox(width: 10),
          const Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('QSM', style: TextStyle(fontWeight: FontWeight.bold)),
                Text(
                  'QUINCAILLERIE STOCK MANAGER',
                  style: TextStyle(fontSize: 11, letterSpacing: 1.1),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
      actions: [
        if (canManageProducts)
          IconButton(
            tooltip: 'Ajouter une catégorie',
            onPressed: _addCategory,
            icon: const Icon(Icons.category_outlined),
          ),
        if (session != null)
          if (narrow)
            IconButton(
              tooltip: 'Se déconnecter (${session.displayName})',
              onPressed: widget.onSignOut,
              icon: const Icon(Icons.logout),
            )
          else
            TextButton.icon(
              onPressed: widget.onSignOut,
              icon: const Icon(Icons.logout),
              label: Text(session.displayName),
            ),
        const SizedBox(width: 8),
      ],
      body: SafeArea(
        top: false,
        child: LayoutBuilder(builder: (context, constraints) {
          if (!canReadProducts) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text('Choisis un module pour commencer.'),
              ),
            );
          }
          final scrollPage =
              constraints.maxWidth < AdaptiveScaffold.railBreakpoint ||
                  constraints.maxHeight < 500 ||
                  Theme.of(context).platform == TargetPlatform.android;
          const padding = EdgeInsets.all(20);
          final children = [
            Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  'Catalogue des produits',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                Chip(label: Text('${_products.length} produit(s)')),
                if (canManageProducts)
                  FilledButton.icon(
                    onPressed: _newProduct,
                    icon: const Icon(Icons.add),
                    label: const Text('Nouveau produit'),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Align(
              alignment: Alignment.centerLeft,
              child: SizedBox(
                width: 460,
                child: TextField(
                  controller: _search,
                  focusNode: _searchFocus,
                  onChanged: (_) => _refresh(filterByBarcode: false),
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search),
                    hintText: 'Rechercher par nom, référence ou code-barres',
                    suffixIcon: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (BarcodeScanButton.isSupported)
                          BarcodeScanButton(onScanned: (code) {
                            _search.text = code;
                            _refresh(filterByBarcode: true);
                          }),
                        IconButton(
                          tooltip: 'Effacer la recherche',
                          onPressed: () {
                            _search.clear();
                            _refresh(filterByBarcode: false);
                          },
                          icon: const Icon(Icons.clear),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            if (scrollPage)
              _catalogueCard(canManageProducts, scrollRows: false)
            else
              Expanded(
                child: _catalogueCard(canManageProducts, scrollRows: true),
              ),
            const SizedBox(height: 8),
            Text(
              'Prototype local • ${_categories.length} catégorie(s) • Données enregistrées sur cet appareil',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ];
          final page = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: children,
          );
          return scrollPage
              ? SingleChildScrollView(padding: padding, child: page)
              : Padding(padding: padding, child: page);
        }),
      ),
    );
  }

  Widget _catalogueCard(bool canManageProducts, {required bool scrollRows}) {
    Widget content;
    if (_loading) {
      content = const Center(
        child: Padding(
          padding: EdgeInsets.all(12),
          child: CircularProgressIndicator(),
        ),
      );
    } else if (_error != null || _products.isEmpty) {
      content = Center(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Text(
            _error ??
                (_filterByBarcode
                    ? 'Aucun produit actif ne correspond à ce code.'
                    : 'Aucun produit. Cliquez sur « Nouveau produit » pour commencer.'),
            textAlign: TextAlign.center,
          ),
        ),
      );
    } else {
      final table = DataTable(
        columns: const [
          DataColumn(label: Text('Référence')),
          DataColumn(label: Text('Désignation')),
          DataColumn(label: Text('Catégorie')),
          DataColumn(label: Text('Unité')),
          DataColumn(label: Text('Prix de vente')),
          DataColumn(label: Text('Actions')),
        ],
        rows: [
          for (final product in _products)
            DataRow(cells: [
              DataCell(Text(product.sku)),
              DataCell(Text(product.name),
                  onTap:
                      canManageProducts || product.barcode?.isNotEmpty == true
                          ? () => _labelProduct(product)
                          : null),
              DataCell(Text(product.categoryName ?? '—')),
              DataCell(Text(product.unit)),
              DataCell(Text(product.salePrice.toStringAsFixed(2))),
              DataCell(Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (canManageProducts || product.barcode?.isNotEmpty == true)
                    IconButton(
                      tooltip: 'Étiquette Code 128',
                      onPressed: () => _labelProduct(product),
                      icon: const Icon(Icons.qr_code_2),
                    ),
                  if (canManageProducts) ...[
                    IconButton(
                      tooltip: 'Modifier',
                      onPressed: () => _editProduct(product),
                      icon: const Icon(Icons.edit_outlined),
                    ),
                    IconButton(
                      tooltip: 'Archiver',
                      onPressed: () => _archive(product),
                      icon: const Icon(Icons.archive_outlined),
                    ),
                  ],
                ],
              )),
            ]),
        ],
      );
      content = SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 850),
          child: scrollRows ? SingleChildScrollView(child: table) : table,
        ),
      );
    }
    return Card(clipBehavior: Clip.antiAlias, child: content);
  }
}
