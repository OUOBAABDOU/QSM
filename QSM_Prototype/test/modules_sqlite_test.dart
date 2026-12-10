import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:qsm/data/app_database.dart';
import 'package:qsm/data/product_repository.dart';
import 'package:qsm/data/purchase_repository.dart';
import 'package:qsm/data/sales_repository.dart';
import 'package:qsm/data/stock_repository.dart';
import 'package:qsm/main.dart';
import 'package:qsm/screens/home_screen.dart';
import 'package:qsm/models/purchase_line_input.dart';
import 'package:qsm/models/sale_line_input.dart';
import 'package:sqflite/sqflite.dart';

const _store = 'location_store_main';
const _warehouse = 'location_warehouse_main';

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

  for (final version in [1, 2, 18, 19, 20]) {
    test('Migration additive depuis la base v$version', () async {
      final db = await openDatabaseForTest(version: version);
      final productId = await _addProduct('QSM-MIG', 'Produit à conserver');
      final before = (await db.query('products')).single;
      final categories = await db.query('categories', orderBy: 'id');
      if (version >= 2) {
        await StockRepository()
            .receive(productId: productId, locationId: _store, quantity: 11);
      }
      final oldSale = version == 20
          ? await SalesRepository(db).createDocument(
              number: 'VTE-AVANT-RESERVATIONS',
              type: 'SALE',
              locationId: _store,
              channel: 'RETAIL',
              paymentMode: 'CASH',
              lines: [
                SaleLineInput(productId: productId, quantity: 4, unitPrice: 60)
              ],
            )
          : null;
      await db.close();

      final upgraded = await openDatabaseForTest();
      expect(await upgraded.getVersion(), AppDatabase.schemaVersion);
      expect((await upgraded.query('products')).single, {
        ...before,
        'wholesale_price': null,
        'professional_price': null,
      });
      expect(await upgraded.query('categories', orderBy: 'id'), categories);
      expect(await upgraded.rawQuery('PRAGMA foreign_key_check'), isEmpty);
      expect(await upgraded.query('purchase_orders'), isEmpty);
      expect(await StockRepository().locations(), hasLength(2));
      expect(await StockRepository().balance(productId, _store),
          version >= 2 ? 11 : 0);
      expect(await upgraded.query('sale_stock_reservations'), isEmpty);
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
    await _enter(tester, 'Référence de commande', 'ACH-VIS');
    await _enter(tester, 'Quantité commandée', '10');
    await _enter(tester, 'Coût unitaire', '45,75');
    await _tap(tester, find.text('Enregistrer'));
    final order = find.widgetWithText(ListTile, 'ACH-VIS');
    await _waitFor(tester, order);
    await tester.pumpAndSettle();

    await _tap(tester, order);
    await _waitFor(tester, find.text('Réceptionner'));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Réceptionner'));
    await _waitFor(tester, find.text('Réception de commande'));
    await tester.pumpAndSettle();
    await _enter(tester, 'Référence de réception', 'BR-VIS');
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
    await _waitFor(tester, find.textContaining('BR-VIS'));
    expect(tester.takeException(), isNull);
  });
}
