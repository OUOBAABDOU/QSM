import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:qsm/data/app_database.dart';
import 'package:qsm/data/cash_repository.dart';
import 'package:qsm/data/inventory_repository.dart';
import 'package:qsm/data/pos_repository.dart';
import 'package:qsm/data/product_repository.dart';
import 'package:qsm/data/purchase_repository.dart';
import 'package:qsm/data/sales_repository.dart';
import 'package:qsm/data/security_repository.dart';
import 'package:qsm/data/stock_repository.dart';
import 'package:qsm/data/store_device_repository.dart';
import 'package:qsm/data/store_offline_stock.dart';
import 'package:qsm/data/store_starting_stock.dart';
import 'package:qsm/main.dart';
import 'package:qsm/screens/home_screen.dart';
import 'package:qsm/models/purchase_line_input.dart';
import 'package:qsm/models/sale_line_input.dart';
import 'package:sqflite/sqflite.dart';

const _store = 'location_store_main';
const _warehouse = 'location_warehouse_main';

Future<QsmSession> _pairedOwner(Database db,
    {String serverRole = 'STOCK_KEEPER'}) async {
  final security = SecurityRepository(db);
  await security.createOwner(
    username: 'proprietaire',
    displayName: 'Propriétaire test',
    password: 'Mot-de-passe-essai',
  );
  final session = (await security.login(
    'proprietaire',
    'Mot-de-passe-essai',
    platform: 'test',
  ))!;
  await db.insert('qsm_store_devices', {
    'device_id': session.deviceId,
    'name': 'Téléphone de test',
    'store_id': 'magasin-test',
    'store_name': 'Magasin principal',
    'login': 'magasinier',
    'role': serverRole,
    'paired_at': '2026-01-01T10:00:00Z',
    'address': 'https://qsm.test',
    'verified_at': '2026-01-01T10:00:00Z',
  });
  return session;
}

StoreStartingStock _startingStock(QsmSession session,
        {List<Map<String, Object?>> extraLocations = const []}) =>
    StoreStartingStock({
      'device': {
        'device_id': session.deviceId,
        'store_id': 'magasin-test',
      },
      'captured_at': '2026-01-01T10:00:00Z',
      'position': 1,
      'locations': [
        {
          'id': 'emplacement-serveur',
          'code': 'MAG-01',
          'name': 'Magasin principal',
          'location_type': 'STORE',
        },
        ...extraLocations,
      ],
      'products': [
        {
          'id': 'produit-serveur',
          'sku': 'QSM-TEST',
          'name': 'Article de test',
          'stock_unit': 'pièce',
          'retail_minor': 6000,
          'codes': [
            {'code': 'TEST-PIECE', 'unit': 'pièce', 'stock_factor': '1'},
            {'code': 'TEST-CARTON', 'unit': 'carton', 'stock_factor': '20'},
          ],
        },
      ],
      'balances': [
        {
          'product_id': 'produit-serveur',
          'location_id': 'emplacement-serveur',
          'on_hand_qty': '28',
        },
      ],
    });

class _Documents extends PathProviderPlatform {
  _Documents(this.directory);

  final Directory directory;

  @override
  Future<String?> getApplicationDocumentsPath() async => directory.path;
}

Future<String> _addProduct(String sku, String name) async {
  final catalog = ProductRepository();
  final categoryId = (await catalog.categories()).first['id'] as String;
  await catalog.save(
    sku: sku,
    name: name,
    categoryId: categoryId,
    unit: 'pièce',
    purchasePrice: 50,
    salePrice: 60,
    minStock: 2,
  );
  return (await catalog.list(search: sku)).single.id;
}

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  final stopwatch = Stopwatch()..start();
  while (stopwatch.elapsed < const Duration(seconds: 8)) {
    await tester.pump(const Duration(milliseconds: 30));
    if (finder.evaluate().isNotEmpty) return;
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
  }
  expect(finder, findsWidgets);
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pump();
}

Future<void> _enter(WidgetTester tester, String label, String value) async {
  final field = find.widgetWithText(TextFormField, label);
  await tester.ensureVisible(field);
  await tester.enterText(field, value);
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory documents;
  late PathProviderPlatform original;
  Database? connection;

  setUp(() {
    documents = Directory.systemTemp.createTempSync('qsm-modules-test-');
    original = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Documents(documents);
    connection = null;
  });

  tearDown(() async {
    PathProviderPlatform.instance = original;
    final db = connection;
    if (db != null && db.isOpen) await db.close();
    final folder = Directory(path.join(documents.path, 'qsm'));
    if (folder.existsSync()) {
      await databaseFactory
          .deleteDatabase(path.join(folder.path, 'qsm_local.db'));
      folder.deleteSync();
    }
    documents.deleteSync();
  });

  Future<Database> openDatabaseForTest(
      {int version = AppDatabase.schemaVersion}) async {
    await AppDatabase.instance.initialize(version: version);
    return connection = AppDatabase.instance.db;
  }

  test('Les ventes à crédit ne sont pas accordées par défaut au caissier',
      () async {
    final old = await openDatabaseForTest(version: 34);
    await old.insert('qsm_role_permissions', {
      'role_id': 'CASHIER',
      'permission_code': 'sales.credit',
    });
    await old.close();
    connection = null;

    final upgraded = await openDatabaseForTest();
    final cashier = await upgraded.query('qsm_role_permissions',
        where: "role_id = 'CASHIER' AND permission_code = 'sales.credit'");
    final manager = await upgraded.query('qsm_role_permissions',
        where: "role_id = 'MANAGER' AND permission_code = 'sales.credit'");
    expect(cashier, isEmpty);
    expect(manager, isNotEmpty);
  });

  test('Le même stock de départ est repris une seule fois', () async {
    final db = await openDatabaseForTest();
    final session = await _pairedOwner(db);
    final devices = StoreDeviceRepository(session);
    final snapshot = _startingStock(session);
    expect(await devices.importStartingStock(snapshot), isTrue);
    final product =
        (await ProductRepository().list(barcode: 'TEST-CARTON')).single;
    expect(product.sku, 'QSM-TEST');
    expect(await StockRepository().balance(product.id, _store), 28);
    expect((await db.query('product_unit_conversions')).single['stock_factor'],
        20);
    await StockRepository()
        .receive(productId: product.id, locationId: _store, quantity: 1);
    expect(await devices.importStartingStock(snapshot), isFalse);
    expect(await StockRepository().balance(product.id, _store), 29);
    expect((await db.query('qsm_starting_stock')).single['feed_position'], 1);
    final outgoing = (await db.query('qsm_outgoing_operations')).single;
    expect(outgoing['state'], 'PENDING');
    expect(jsonDecode(outgoing['payload'] as String)['stock'], [
      {
        'product_id': 'produit-serveur',
        'location_id': 'emplacement-serveur',
        'quantity': '1.0'
      },
    ]);
    expect(
        await db.query('stock_movements', where: "movement_type = 'OPENING'"),
        hasLength(1));
  });

  test('Un transfert sur appareil associé rejoint le journal du magasin',
      () async {
    final db = await openDatabaseForTest();
    final session = await _pairedOwner(db);
    await StoreDeviceRepository(session)
        .importStartingStock(_startingStock(session, extraLocations: [
      {
        'id': 'emplacement-depot',
        'code': 'DEP-01',
        'name': 'Dépôt principal',
        'location_type': 'WAREHOUSE',
      },
    ]));
    final product =
        (await ProductRepository().list(barcode: 'TEST-PIECE')).single;
    await StockRepository().transfer(
      productId: product.id,
      fromLocationId: _store,
      toLocationId: _warehouse,
      quantity: 5,
      reference: 'TRF-TEST',
      actor: session,
    );
    expect(await StockRepository().balance(product.id, _store), 23);
    expect(await StockRepository().balance(product.id, _warehouse), 5);
    final operation = (await db.query('qsm_outgoing_operations')).single;
    expect(operation['kind'], 'TRANSFER');
    expect(operation['state'], 'PENDING');
    final payload = jsonDecode(operation['payload'] as String) as Map;
    expect(payload['kind'], 'TRANSFER');
    expect(payload['reference'], 'TRF-TEST');
    expect(payload['stock'], [
      {
        'product_id': 'produit-serveur',
        'location_id': 'emplacement-serveur',
        'quantity': '-5.0'
      },
      {
        'product_id': 'produit-serveur',
        'location_id': 'emplacement-depot',
        'quantity': '5.0'
      },
    ]);
  });

  test('Un ajustement de stock sur appareil associé rejoint le journal',
      () async {
    final db = await openDatabaseForTest();
    final session = await _pairedOwner(db);
    await StoreDeviceRepository(session)
        .importStartingStock(_startingStock(session));
    final product =
        (await ProductRepository().list(barcode: 'TEST-PIECE')).single;
    final inventory = InventoryRepository(session);
    final reference = await inventory.adjustment(
        product.id, _store, -3, 'Casse constatée', 'ajust-1');
    expect(reference, startsWith('AJ-'));
    expect(await StockRepository().balance(product.id, _store), 25);
    final operation = (await db.query('qsm_outgoing_operations')).single;
    expect(operation['kind'], 'ADJUSTMENT');
    expect(operation['state'], 'PENDING');
    final payload = jsonDecode(operation['payload'] as String) as Map;
    expect(payload['reference'], reference);
    expect(payload['stock'], [
      {
        'product_id': 'produit-serveur',
        'location_id': 'emplacement-serveur',
        'quantity': '-3.0'
      },
    ]);
    expect(payload['payments'], isEmpty);
    expect(payload.containsKey('total_minor'), isFalse);
  });

  test('Une base v22 vérifie ses soldes sans ajouter de mouvement', () async {
    final previous = await openDatabaseForTest(version: 22);
    final session = await _pairedOwner(previous);
    final stock = _startingStock(session);
    await previous.transaction((txn) async {
      await stock.apply(txn);
      await txn.insert('qsm_starting_stock', {
        'singleton': 1,
        'store_id': stock.storeId,
        'captured_at': stock.capturedAt.toIso8601String(),
      });
    });
    await previous.close();

    final db = await openDatabaseForTest();
    final restored = (await SecurityRepository(db)
        .login('proprietaire', 'Mot-de-passe-essai', platform: 'test'))!;
    final devices = StoreDeviceRepository(restored);
    expect((await devices.state()).position, isNull);
    expect(await devices.importStartingStock(_startingStock(restored)), isTrue);
    expect((await devices.state()).position, 1);
    expect(await db.query('stock_movements'), hasLength(1));
  });

  test('Le quota, la vente POS et ses règlements sont écrits ensemble',
      () async {
    final db = await openDatabaseForTest();
    final session = await _pairedOwner(db, serverRole: 'OWNER');
    await StoreDeviceRepository(session)
        .importStartingStock(_startingStock(session));
    final product =
        (await ProductRepository().list(barcode: 'TEST-PIECE')).single;
    final cash = CashRepository(db);
    final cashSession = await cash.openSession(
        cashRegisterId: 'cash_register_main', openingAmountMinor: 0);
    final otherRegister = await cash.createRegister(name: 'Caisse témoin');
    final otherSession = await cash.openSession(
        cashRegisterId: otherRegister, openingAmountMinor: 0);
    final quota = {
      'device_id': session.deviceId,
      'register_id': 'cash_register_main',
      'product_id': 'produit-serveur',
      'location_id': 'emplacement-serveur',
      'granted_qty': '4.000000',
      'used_qty': '0.000000',
    };
    await db.transaction(
        (txn) => StoreOfflineStock.cache(txn, session.deviceId, [quota]));

    Future<String> draft(String number) => SalesRepository(db).createDocument(
            number: number,
            type: 'SALE',
            locationId: _store,
            channel: 'RETAIL',
            paymentMode: 'CASH',
            lines: [
              SaleLineInput(productId: product.id, quantity: 2, unitPrice: 60)
            ]);
    const tenders = [PosTender('cash', 8000), PosTender('mobile_money', 4000)];
    final sale = await draft('VTE-PARTAGE');
    final pos = PosRepository(session);
    await expectLater(
        pos.finalize(sale, otherSession, tenders, 'essai-autre-caisse'),
        throwsStateError);
    expect(await StockRepository().balance(product.id, _store), 28);
    expect(await cash.transactions(otherSession), isEmpty);
    expect(await db.query('qsm_outgoing_operations'), isEmpty);
    await pos.finalize(sale, cashSession, tenders, 'essai-vente-partagee');
    await pos.finalize(sale, cashSession, tenders, 'essai-vente-partagee');

    final operation = (await db.query('qsm_outgoing_operations')).single;
    final payload = jsonDecode(operation['payload'] as String) as Map;
    expect(operation['id'], sale);
    expect(payload['kind'], 'SALE');
    expect(payload['total_minor'], 12000);
    expect(payload['offline_sale'],
        {'device_id': session.deviceId, 'register_id': 'cash_register_main'});
    expect((payload['stock'] as List).single['quantity'], '-2.0');
    final payments = (payload['payments'] as List).cast<Map>();
    expect(payments.map((p) => p['amount_minor']), [8000, 4000]);
    expect(payments.map((p) => p['id']).toSet(),
        (await cash.transactions(cashSession)).map((p) => p['id']).toSet());
    expect(await StockRepository().balance(product.id, _store), 26);
    expect(await cash.expectedCashBalance(cashSession), 8000);
    await db.transaction(
        (txn) => StoreOfflineStock.cache(txn, session.deviceId, [quota]));
    final spent = (await db.query('qsm_offline_stock')).single;
    expect(spent['used_micros'], 2000000);
    expect(spent['valid'], 1);

    final rejected = await draft('VTE-ANNULATION');
    await db.execute('''
      CREATE TEMP TRIGGER reject_shared_sale BEFORE INSERT ON qsm_outgoing_operations
      BEGIN SELECT RAISE(ABORT, 'File indisponible'); END
    ''');
    await expectLater(
        pos.finalize(rejected, cashSession, tenders, 'essai-annulation'),
        throwsA(isA<DatabaseException>()));
    expect(await StockRepository().balance(product.id, _store), 26);
    expect(await cash.transactions(cashSession), hasLength(2));
    expect(
        (await db.query('qsm_offline_stock')).single['used_micros'], 2000000);
    expect(
        (await db.query('sales_documents',
                where: 'id = ?', whereArgs: [rejected]))
            .single['status'],
        'DRAFT');
  });

  test('La migration v24 conserve une réception encore en attente', () async {
    final previous = await openDatabaseForTest(version: 23);
    final session = await _pairedOwner(previous);
    await StoreDeviceRepository(session)
        .importStartingStock(_startingStock(session));
    final product =
        (await ProductRepository().list(barcode: 'TEST-PIECE')).single;
    await StockRepository().receive(
        productId: product.id,
        locationId: _store,
        quantity: 20,
        reference: 'REC-AVANT-REPRISE');
    final pending = (await previous.query('qsm_outgoing_operations')).single;
    await previous.close();

    final db = await openDatabaseForTest();
    expect((await db.query('qsm_outgoing_operations')).single,
        {...pending, 'evidence': null});
    expect(await db.query('qsm_offline_stock'), isEmpty);
    expect(await StockRepository().balance(product.id, _store), 48);
  });

  test('Un écart de stock annule la reprise et conserve la base locale',
      () async {
    final db = await openDatabaseForTest();
    final session = await _pairedOwner(db);
    final product = await _addProduct('QSM-TEST', 'Article déjà utilisé');
    await StockRepository()
        .receive(productId: product, locationId: _store, quantity: 3);
    await expectLater(
      StoreDeviceRepository(session)
          .importStartingStock(_startingStock(session)),
      throwsStateError,
    );
    expect(await StockRepository().balance(product, _store), 3);
    expect((await db.query('products')).single['server_id'], isNull);
    expect(await db.query('qsm_shared_product_codes'), isEmpty);
    expect(await db.query('qsm_starting_stock'), isEmpty);
  });

  for (final version in [1, 2, 18, 19, 20, 21, 26, 29, 31, 35]) {
    test('Migration additive depuis la base v$version', () async {
      final db = await openDatabaseForTest(version: version);
      final productId = await _addProduct('QSM-MIG', 'Produit à conserver');
      final before = (await db.query('products')).single;
      final categories = await db.query('categories', orderBy: 'id');
      if (version >= 2) {
        await StockRepository()
            .receive(productId: productId, locationId: _store, quantity: 11);
      }
      final oldSale = version == 20 ? 'sale-before-reservations' : null;
      if (oldSale != null) {
        final now = DateTime.now().toIso8601String();
        await db.insert('sales_documents', {
          'id': oldSale,
          'document_number': 'VTE-AVANT-RESERVATIONS',
          'document_type': 'SALE',
          'sale_channel': 'RETAIL',
          'payment_mode': 'CASH',
          'location_id': _store,
          'document_date': now,
          'status': 'DRAFT',
          'subtotal': 240,
          'discount_total': 0,
          'tax_total': 0,
          'grand_total': 240,
          'created_at': now,
          'updated_at': now,
        });
        await db.insert('sales_document_lines', {
          'id': 'line-before-reservations',
          'document_id': oldSale,
          'product_id': productId,
          'quantity': 4,
          'unit_price': 60,
          'discount_rate': 0,
          'tax_rate': 0,
          'line_subtotal': 240,
          'line_discount': 0,
          'line_tax': 0,
          'line_total': 240,
        });
      }
      final oldCustomer = version == 26
          ? await SalesRepository(db).createCustomer(
              code: 'CLI-MIG', name: 'Client existant', creditLimit: 123.45)
          : null;
      await db.close();

      final upgraded = await openDatabaseForTest();
      expect(await upgraded.getVersion(), AppDatabase.schemaVersion);
      expect((await upgraded.query('products')).single, {
        ...before,
        'wholesale_price': null,
        'professional_price': null,
        'image_data': null,
        'consignment_minor': 0,
        if (version < 22) 'server_id': null,
      });
      const categoryPrefixes = {
        'Ciment et liants': 'CIM',
        'Fer et acier': 'FER',
        'Plomberie': 'PLB',
        'Électricité': 'ELEC',
        'Outillage': 'OUT',
        'Peinture': 'PEINT',
        'Divers': 'DIV',
      };
      expect(
        await upgraded.query('categories', orderBy: 'id'),
        categories
            .map((row) => {
                  ...row,
                  'active': 1,
                  'sku_prefix': categoryPrefixes[row['name']],
                })
            .toList(),
      );
      expect(await upgraded.rawQuery('PRAGMA foreign_key_check'), isEmpty);
      expect(await upgraded.query('purchase_orders'), isEmpty);
      expect(await StockRepository().locations(), hasLength(2));
      expect(await StockRepository().balance(productId, _store),
          version >= 2 ? 11 : 0);
      expect(await upgraded.query('sale_stock_reservations'), isEmpty);
      expect(
          await upgraded.rawQuery(
              "SELECT name FROM pragma_table_info('sales_document_lines') WHERE name = 'unit_cost_at_sale'"),
          hasLength(1));
      expect(
          await upgraded.rawQuery(
              "SELECT name FROM pragma_table_info('cash_expenses') WHERE name = 'expense_kind'"),
          hasLength(1));
      if (oldCustomer != null) {
        final customers = await upgraded
            .query('customers', where: 'id = ?', whereArgs: [oldCustomer]);
        expect(customers.single, containsPair('credit_limit_minor', 12345));
      }
      if (oldSale != null) {
        final sales = SalesRepository(upgraded);
        expect((await sales.listDocuments()).single,
            containsPair('stock_reserved', 0));
        await sales.reserveStock(oldSale);
        expect((await sales.listDocuments()).single,
            containsPair('stock_reserved', 1));
        expect(await StockRepository().balance(productId, _store), 11);
      }
    });
  }

  test('Entrée, sortie et transfert sans stock négatif', () async {
    await openDatabaseForTest();
    final id = await _addProduct('QSM-STOCK', 'Vis');
    final stock = StockRepository();
    await stock.receive(productId: id, locationId: _store, quantity: 10.5);
    await stock.issue(productId: id, locationId: _store, quantity: 2.5);
    await stock.transfer(
      productId: id,
      fromLocationId: _store,
      toLocationId: _warehouse,
      quantity: 3.5,
    );
    await expectLater(
      stock.issue(productId: id, locationId: _store, quantity: 5),
      throwsStateError,
    );
    await expectLater(
      stock.receive(
          productId: id, locationId: _store, quantity: double.infinity),
      throwsArgumentError,
    );
    await expectLater(
      stock.transfer(
        productId: id,
        fromLocationId: _warehouse,
        toLocationId: _store,
        quantity: 4,
      ),
      throwsStateError,
    );
    expect(await stock.balance(id, _store), 4.5);
    expect(await stock.balance(id, _warehouse), 3.5);
    expect(await stock.history(productId: id), hasLength(4));
    final depotHistory = await stock.history(locationId: _warehouse);
    expect(depotHistory.single.type, 'TRANSFER_IN');
  });

  test('Réceptions multiples et annulation intégrale d’un bon refusé',
      () async {
    final db = await openDatabaseForTest();
    final firstId = await _addProduct('QSM-ACH-A', 'Ciment');
    final secondId = await _addProduct('QSM-ACH-B', 'Additif');
    final purchase = PurchaseRepository(db);
    final stock = StockRepository();
    final supplier = await purchase.createSupplier(
        code: 'FOUR-QSM', name: 'Fournisseur de test');
    await purchase.updateSupplier(supplier, {'phone': '00226 00 00 00 00'});
    expect((await purchase.suppliers(search: 'FOUR-QSM')).single['phone'],
        '00226 00 00 00 00');

    final order = await purchase.createPurchaseOrder(
      orderNumber: 'ACH-TEST',
      supplierId: supplier,
      lines: [
        PurchaseLineInput(productId: firstId, quantity: 10, unitCost: 25.75),
        PurchaseLineInput(
            productId: secondId, quantity: 0.0000005, unitCost: 10),
      ],
    );
    final lines = await purchase.orderDetails(order);
    final lineIds = {
      for (final line in lines) line['product_id']: line['id'] as String
    };
    final first = lineIds[firstId]!;
    final second = lineIds[secondId]!;

    Future<String> receive(String reference, Map<String, double> quantities,
            {String location = _warehouse}) =>
        purchase.receivePurchase(
          purchaseOrderId: order,
          receiptNumber: reference,
          locationId: location,
          quantities: quantities,
        );

    expect((await purchase.purchaseOrders()).single['status'], 'ORDERED');
    await receive('BR-TEST-1', {first: 4});
    await expectLater(
        receive('BR-TEST-REFUSE', {first: 2, second: 1}), throwsStateError);
    await expectLater(
        receive('BR-TEST-1', {first: 1}), throwsA(isA<DatabaseException>()));
    expect(await purchase.receiptHistory(purchaseOrderId: order), hasLength(1));
    expect(await stock.balance(firstId, _warehouse), 4);
    expect(await stock.balance(secondId, _warehouse), 0);
    expect(await stock.history(), hasLength(1));

    await receive('BR-TEST-2', {first: 6});
    expect((await purchase.purchaseOrders()).single['status'],
        'PARTIALLY_RECEIVED');
    await receive('BR-TEST-3', {second: 0.0000005}, location: _store);
    expect((await purchase.purchaseOrders()).single['status'], 'RECEIVED');
    await expectLater(receive('BR-TEST-4', {first: 1}), throwsStateError);
    expect(await stock.balance(firstId, _warehouse), 10);
    expect(await stock.balance(secondId, _store), 0.0000005);
    expect(await stock.history(), hasLength(3));
    expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
  });

  testWidgets('Une réception depuis Achats apparaît dans Stocks',
      (tester) async {
    await tester.runAsync(() async {
      await openDatabaseForTest();
      await _addProduct('QSM-VIS', 'Boîte de vis');
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(const QsmApp(initialScreen: HomeScreen()));
    await _waitFor(tester, find.text('QSM-VIS'));

    await _tap(tester, find.text('Achats'));
    await _waitFor(tester, find.text('Aucune commande.'));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Fournisseurs'));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Nouveau fournisseur'));
    await tester.pumpAndSettle();
    await _enter(tester, 'Code fournisseur', 'FOUR-VIS');
    await _enter(tester, 'Nom du fournisseur', 'Fournisseur de vis');
    await _tap(tester, find.text('Enregistrer'));
    await _waitFor(tester, find.widgetWithText(ListTile, 'Fournisseur de vis'));
    await tester.pumpAndSettle();

    await _tap(tester, find.text('Commandes'));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Nouvelle commande'));
    await tester.pumpAndSettle();
    await _enter(tester, 'Quantité commandée', '10');
    await _enter(tester, 'Coût unitaire', '45,75');
    await _tap(tester, find.text('Enregistrer'));
    final orderNumber = 'ACH-${DateTime.now().year}-000001';
    final order = find.widgetWithText(ListTile, orderNumber);
    await _waitFor(tester, order);
    await tester.pumpAndSettle();

    await _tap(tester, order);
    await _waitFor(tester, find.text('Réceptionner'));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Réceptionner'));
    await _waitFor(tester, find.text('Réception de commande'));
    await tester.pumpAndSettle();
    await _enter(tester, 'Boîte de vis', '4,5');
    await _tap(tester, find.text('Enregistrer la réception'));
    await _waitFor(
        tester, find.text('Fournisseur de vis · Réception partielle'));
    await tester.pumpAndSettle();

    await _tap(tester, find.byType(BackButton));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Stocks'));
    await _waitFor(tester, find.text('4.5 pièce'));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Historique'));
    await _waitFor(
        tester, find.textContaining('REC-${DateTime.now().year}-000001'));
    expect(tester.takeException(), isNull);
  });
}
