import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../data/local_backup_repository.dart';
import '../data/experience_repository.dart';
import '../data/security_repository.dart';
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
import 'local_backup_screen.dart';
import 'product_label_screen.dart';
import 'purchase_screen.dart';
import 'reports_screen.dart';
import 'sales_screen.dart';
import 'simple_home.dart';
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
  int _salesTabIndex = 0;
  String? _error;
  InterfaceMode _mode = InterfaceMode.simplified;
  InstallationProfile _profile = const InstallationProfile();
  QsmSession? _experienceSession;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final session = SessionScope.of(context);
    if (session != null && session != _experienceSession) {
      _experienceSession = session;
      _mode = InterfaceMode.simplified;
      _profile = const InstallationProfile();
      _loadExperience(session);
    }
    if (!_catalogueRequested &&
        (SessionScope.of(context)?.can('products.read') ?? true)) {
      _catalogueRequested = true;
      _refresh();
    }
  }

  Future<void> _loadExperience(QsmSession session) async {
    try {
      final repo = ExperienceRepository(session);
      final (mode, profile) = await (repo.mode(), repo.profile()).wait;
      if (!mounted || _experienceSession != session) return;
      setState(() {
        _mode = mode;
        _profile = profile;
      });
    } catch (error) {
      if (mounted && _experienceSession == session) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<void> _changeMode(QsmSession session, InterfaceMode mode) async {
    try {
      await ExperienceRepository(session).saveMode(mode);
      if (mounted) setState(() => _mode = mode);
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
    }
  }

  Future<void> _editOwnProfile(QsmSession session) async {
    final controller = TextEditingController(text: session.displayName);
    final formKey = GlobalKey<FormState>();
    try {
      final name = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Mon profil'),
          content: Form(
            key: formKey,
            child: TextFormField(
              controller: controller,
              autofocus: true,
              maxLength: 80,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Nom affiché'),
              validator: (value) => value == null || value.trim().isEmpty
                  ? 'Saisis ton nom.'
                  : null,
              onFieldSubmitted: (_) {
                if (formKey.currentState!.validate()) {
                  Navigator.pop(dialogContext, controller.text.trim());
                }
              },
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Annuler')),
            FilledButton(
              onPressed: () {
                if (formKey.currentState!.validate()) {
                  Navigator.pop(dialogContext, controller.text.trim());
                }
              },
              child: const Text('Enregistrer'),
            ),
          ],
        ),
      );
      if (name == null) return;
      await session.repository.updateOwnDisplayName(session, name);
      if (mounted) {
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Nom du profil mis à jour.')));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    } finally {
      controller.dispose();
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
        builder: (_) => ProductForm(
            repository: _repo,
            categories: _categories,
            simplified: SessionScope.of(context) != null &&
                _mode == InterfaceMode.simplified));
    if (saved == true) _refresh();
  }

  Future<void> _editProduct(Product product) async {
    final saved = await showDialog<bool>(
        context: context,
        builder: (_) => ProductForm(
            repository: _repo,
            categories: _categories,
            product: product,
            simplified: SessionScope.of(context) != null &&
                _mode == InterfaceMode.simplified));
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
    final simplified = session != null && _mode == InterfaceMode.simplified;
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
      if (can('sales.read'))
        module(
            'sales',
            _profile.activity == ActivityProfile.maquis
                ? 'Vente boissons'
                : 'Ventes',
            _profile.activity == ActivityProfile.maquis
                ? Icons.local_drink_outlined
                : Icons.point_of_sale,
            SalesScreen(
              simplified: simplified,
              maquisMode: _profile.activity == ActivityProfile.maquis,
              initialTabIndex: _profile.activity == ActivityProfile.maquis
                  ? 0
                  : _salesTabIndex,
              onTabChanged: (index) => _salesTabIndex = index,
            ),
            'sales.read'),
      if (can('stock.read'))
        module(
            'stock',
            'Stocks',
            Icons.warehouse_outlined,
            StockScreen(session: session, simplified: simplified),
            'stock.read'),
      if (session != null && can('reports.read'))
        module('reports', 'Rapports', Icons.bar_chart,
            ReportsScreen(session: session), 'reports.read'),
      if (!simplified &&
          can('deliveries.manage') &&
          _profile.enabledModules.contains('deliveries'))
        module('deliveries', 'Livraisons', Icons.local_shipping_outlined,
            const DeliveriesScreen(), 'deliveries.manage'),
      if (can('cash.manage'))
        module('cash', 'Caisse', Icons.payments_outlined, const CashScreen(),
            'cash.manage'),
      if (can('purchases.manage'))
        module('purchases', 'Achats', Icons.shopping_cart_outlined,
            PurchaseScreen(simplified: simplified), 'purchases.manage'),
      if (!simplified &&
          can('sites.manage') &&
          _profile.enabledModules.contains('sites'))
        module('sites', 'Chantiers', Icons.construction_outlined,
            const SitesScreen(), 'sites.manage'),
      if (!simplified &&
          session != null &&
          can('stock.read') &&
          _profile.enabledModules.contains('advanced-stock'))
        module('advanced-stock', 'Stocks avancés', Icons.inventory_outlined,
            AdvancedStockScreen(session: session), 'stock.read'),
      if (session != null &&
          (can('contacts.manage') || can('customers.manage')))
        module(
            'contacts',
            'Contacts',
            Icons.contacts_outlined,
            ContactsScreen(session: session),
            can('contacts.manage') ? 'contacts.manage' : 'customers.manage'),
      if (session != null && adminRights.any(can))
        module(
          'admin',
          'Administration',
          Icons.admin_panel_settings_outlined,
          AdminScreen(
            session: session,
            advancedAccess: !simplified && _profile.advancedAccess,
            onRestoreBackup: widget.onRestoreBackup,
          ),
          adminRights.firstWhere(can),
          onReturn: canReadProducts ? _refresh : null,
        ),
    ];

    Future<void> openModule(String id, {bool quick = false}) async {
      if (_openingModule || id == 'home') return;
      final route =
          modules.where((module) => module.destination.id == id).firstOrNull;
      if (route == null) return;
      _openingModule = true;
      try {
        await session?.check(route.permission);
        if (!context.mounted) return;
        final screen = quick && id == 'sales'
            ? SalesScreen(
                startSale: true,
                simplified: simplified,
                maquisMode: _profile.activity == ActivityProfile.maquis,
                initialTabIndex: 0,
                onTabChanged: (index) => _salesTabIndex = index,
              )
            : quick && id == 'purchases'
                ? PurchaseScreen(startOrder: true, simplified: simplified)
                : route.screen;
        await Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => screen));
        if (context.mounted) await route.onReturn?.call();
        if (id == 'admin' && session != null) await _loadExperience(session);
      } catch (error) {
        if (context.mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(error.toString())));
        }
      } finally {
        _openingModule = false;
      }
    }

    Future<void> simpleAction(String id) async {
      if (session == null) return;
      if (id == 'product') {
        await session.check('products.manage');
        if (mounted) await _newProduct();
      } else if (id == 'day') {
        await session.repository.requireActive(session);
        if (context.mounted) {
          await Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => DailySummaryScreen(
                session: session, language: _profile.language),
          ));
        }
      } else if (id == 'backup') {
        await session.check('backup.manage');
        final restore = widget.onRestoreBackup;
        if (restore == null) throw StateError('Restauration indisponible.');
        if (context.mounted) {
          await Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => LocalBackupScreen(
                repository: LocalBackupRepository(session), restore: restore),
          ));
        }
      } else if (id == 'units') {
        await session.check('products.manage');
        if (context.mounted) {
          await Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => SimpleUnitsScreen(session: session),
          ));
        }
      } else {
        await openModule(id, quick: true);
      }
    }

    final dashboard = session == null
        ? const Center(
            child: Text('Connecte-toi pour voir ton tableau de bord.'))
        : SimpleHome(
            session: session,
            profile: _profile,
            onAction: (id) async {
              try {
                await simpleAction(id);
              } catch (error) {
                if (mounted) {
                  ScaffoldMessenger.of(context)
                      .showSnackBar(SnackBar(content: Text(error.toString())));
                }
              }
            },
          );

    return AdaptiveScaffold(
      destinations: [
        const QsmDestination(
          id: 'home',
          label: 'Accueil',
          icon: Icons.home_outlined,
          selectedIcon: Icons.home,
        ),
        if (!simplified)
          for (final module in modules) module.destination,
      ],
      selectedDestinationId: 'home',
      onDestinationSelected: openModule,
      windowsShortcuts: {
        if (canReadProducts)
          const SingleActivator(LogicalKeyboardKey.keyK, control: true):
              _searchFocus.requestFocus,
        if (canReadProducts)
          const SingleActivator(LogicalKeyboardKey.f2):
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
        if (session != null)
          IconButton(
            tooltip: 'Modifier mon profil',
            onPressed: () => _editOwnProfile(session),
            icon: const Icon(Icons.account_circle_outlined),
          ),
        if (session != null)
          PopupMenuButton<String>(
            tooltip: 'Mode d’interface',
            onSelected: (value) {
              if (value == 'admin') {
                openModule('admin');
              } else {
                _changeMode(session, InterfaceMode.values.byName(value));
              }
            },
            itemBuilder: (_) => [
              if (_profile.advancedAccess && session.can('settings.manage'))
                CheckedPopupMenuItem(
                    value: 'simplified',
                    checked: _mode == InterfaceMode.simplified,
                    child: const Text('Mode simplifié')),
              if (_profile.advancedAccess && session.can('settings.manage'))
                CheckedPopupMenuItem(
                    value: 'advanced',
                    checked: _mode == InterfaceMode.advanced,
                    child: const Text('Mode avancé')),
              if (adminRights.any(can))
                const PopupMenuItem(
                    value: 'admin', child: Text('Administration')),
            ],
          ),
        if (canManageProducts && !simplified)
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
        child: simplified
            ? dashboard
            : DefaultTabController(
                initialIndex: session == null ? 1 : 0,
                length: 2,
                child: Column(
                  children: [
                    Material(
                      color: Theme.of(context).colorScheme.surface,
                      child: const TabBar(
                        tabs: [
                          Tab(
                              icon: Icon(Icons.dashboard_outlined),
                              text: 'Tableau de bord'),
                          Tab(
                              icon: Icon(Icons.inventory_2_outlined),
                              text: 'Catalogue'),
                        ],
                      ),
                    ),
                    Expanded(
                      child: TabBarView(
                        children: [
                          dashboard,
                          LayoutBuilder(builder: (context, constraints) {
                            if (!canReadProducts) {
                              return const Center(
                                child: Padding(
                                  padding: EdgeInsets.all(24),
                                  child:
                                      Text('Choisis un module pour commencer.'),
                                ),
                              );
                            }
                            final scrollPage = constraints.maxWidth <
                                    AdaptiveScaffold.railBreakpoint ||
                                constraints.maxHeight < 500 ||
                                Theme.of(context).platform ==
                                    TargetPlatform.android;
                            const padding = EdgeInsets.all(20);
                            final children = [
                              Wrap(
                                spacing: 12,
                                runSpacing: 8,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(
                                    'Catalogue des produits',
                                    style: Theme.of(context)
                                        .textTheme
                                        .headlineSmall,
                                  ),
                                  Chip(
                                      label: Text(
                                          '${_products.length} produit(s)')),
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
                                    onChanged: (_) =>
                                        _refresh(filterByBarcode: false),
                                    decoration: InputDecoration(
                                      prefixIcon: const Icon(Icons.search),
                                      hintText:
                                          'Rechercher par nom, référence ou code-barres',
                                      suffixIcon: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          if (BarcodeScanButton.isSupported)
                                            BarcodeScanButton(
                                                onScanned: (code) {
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
                                _catalogueCard(canManageProducts,
                                    scrollRows: false)
                              else
                                Expanded(
                                  child: _catalogueCard(canManageProducts,
                                      scrollRows: true),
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
                                ? SingleChildScrollView(
                                    padding: padding, child: page)
                                : Padding(padding: padding, child: page);
                          }),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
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
