import 'package:flutter/material.dart';
import '../data/product_repository.dart';
import '../models/product.dart';
import '../widgets/product_form.dart';
import '../widgets/session_scope.dart';
import 'admin_screen.dart';
import 'advanced_stock_screen.dart';
import 'cash_screen.dart';
import 'contacts_screen.dart';
import 'deliveries_screen.dart';
import 'purchase_screen.dart';
import 'reports_screen.dart';
import 'sales_screen.dart';
import 'sites_screen.dart';
import 'stock_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, this.onSignOut});

  final Future<void> Function()? onSignOut;
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _repo = ProductRepository();
  final _search = TextEditingController();
  List<Product> _products = [];
  List<Map<String, Object?>> _categories = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait(
          [_repo.list(search: _search.text), _repo.categories()]);
      if (!mounted) return;
      setState(() {
        _products = results[0] as List<Product>;
        _categories = results[1] as List<Map<String, Object?>>;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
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
    final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
              title: const Text('Archiver le produit ?'),
              content: Text(
                  '« ${product.name} » ne sera plus affiché dans la liste active. Les données ne seront pas effacées.'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('Annuler')),
                FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text('Archiver'))
              ],
            ));
    if (ok == true && mounted) {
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
    final narrow = MediaQuery.sizeOf(context).width < 600;
    bool can(String permission) => session?.can(permission) ?? true;
    final canManageProducts = can('products.manage');
    final adminRights = [
      'users.manage',
      'roles.manage',
      'audit.read',
      'settings.manage'
    ];

    Widget module(
      String label,
      IconData icon,
      Widget screen,
      String permission,
    ) =>
        OutlinedButton.icon(
          onPressed: () async {
            try {
              await session?.check(permission);
              if (context.mounted)
                await Navigator.of(context)
                    .push(MaterialPageRoute<void>(builder: (_) => screen));
            } catch (error) {
              if (context.mounted)
                ScaffoldMessenger.of(context)
                    .showSnackBar(SnackBar(content: Text(error.toString())));
            }
          },
          icon: Icon(icon),
          label: Text(label),
        );

    return Scaffold(
      appBar: AppBar(
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('QSM', style: TextStyle(fontWeight: FontWeight.bold)),
            Text(
              'QUINCAILLERIE STOCK MANAGER',
              style: TextStyle(fontSize: 11, letterSpacing: 1.1),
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
      ),
      body: SafeArea(
        top: false,
        child: LayoutBuilder(builder: (context, constraints) {
          final scrollPage = narrow ||
              constraints.maxHeight < 500 ||
              Theme.of(context).platform == TargetPlatform.android;
          const padding = EdgeInsets.all(20);
          final children = [
            Wrap(spacing: 10, runSpacing: 8, children: [
              if (can('stock.read'))
                module('Stocks', Icons.warehouse_outlined, const StockScreen(),
                    'stock.read'),
              if (can('purchases.manage'))
                module('Achats', Icons.shopping_cart_outlined,
                    const PurchaseScreen(), 'purchases.manage'),
              if (can('sales.read'))
                module('Ventes', Icons.point_of_sale, const SalesScreen(),
                    'sales.read'),
              if (can('cash.manage'))
                module('Caisse', Icons.payments_outlined, const CashScreen(),
                    'cash.manage'),
              if (can('deliveries.manage'))
                module('Livraisons', Icons.local_shipping_outlined,
                    const DeliveriesScreen(), 'deliveries.manage'),
              if (can('sites.manage'))
                module('Chantiers', Icons.construction_outlined,
                    const SitesScreen(), 'sites.manage'),
              if (session != null && can('stock.read'))
                module('Stocks avancés', Icons.inventory_outlined,
                    AdvancedStockScreen(session: session), 'stock.read'),
              if (session != null && can('contacts.manage'))
                module('Contacts', Icons.contacts_outlined,
                    ContactsScreen(session: session), 'contacts.manage'),
              if (session != null && can('reports.read'))
                module('Rapports', Icons.bar_chart,
                    ReportsScreen(session: session), 'reports.read'),
              if (session != null && adminRights.any(can))
                module(
                  'Administration',
                  Icons.admin_panel_settings_outlined,
                  AdminScreen(session: session),
                  adminRights.firstWhere(can),
                ),
            ]),
            if (can('products.read')) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text(
                    'Catalogue des produits',
                    style: TextStyle(fontSize: 23, fontWeight: FontWeight.bold),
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
                    onChanged: (_) => _refresh(),
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search),
                      hintText: 'Rechercher par nom, référence ou code-barres',
                      suffixIcon: IconButton(
                        onPressed: () {
                          _search.clear();
                          _refresh();
                        },
                        icon: const Icon(Icons.clear),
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
            ],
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
                'Aucun produit. Cliquez sur « Nouveau produit » pour commencer.',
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
              DataCell(Text(product.name)),
              DataCell(Text(product.categoryName ?? '—')),
              DataCell(Text(product.unit)),
              DataCell(Text(product.salePrice.toStringAsFixed(2))),
              DataCell(Row(
                mainAxisSize: MainAxisSize.min,
                children: [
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
