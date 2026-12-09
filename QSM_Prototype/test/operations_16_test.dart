import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:qsm/data/app_database.dart';
import 'package:qsm/data/cash_repository.dart';
import 'package:qsm/data/contacts_repository.dart';
import 'package:qsm/data/expense_repository.dart';
import 'package:qsm/data/inventory_repository.dart';
import 'package:qsm/data/pos_repository.dart';
import 'package:qsm/data/product_repository.dart';
import 'package:qsm/data/purchase_repository.dart';
import 'package:qsm/data/sales_repository.dart';
import 'package:qsm/data/security_repository.dart';
import 'package:qsm/data/stock_repository.dart';
import 'package:qsm/data/stock_traceability.dart';
import 'package:qsm/data/supplier_returns_repository.dart';
import 'package:qsm/main.dart';
import 'package:qsm/models/purchase_line_input.dart';
import 'package:qsm/models/sale_line_input.dart';
import 'package:qsm/reporting/models/report_models.dart';
import 'package:qsm/reporting/repositories/sqlite_reporting_source.dart';
import 'package:sqflite/sqflite.dart';

const _store = 'location_store_main';
const _depot = 'location_warehouse_main';
const _testPassword = 'Passphrase de test QSM';

class _Documents extends PathProviderPlatform {
  _Documents(this.root);
  final Directory root;

  @override
  Future<String?> getApplicationDocumentsPath() async => root.path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late PathProviderPlatform original;
  late Database db;

  setUp(() async {
    root = Directory.systemTemp.createTempSync('qsm16-tests-');
    original = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Documents(root);
    await AppDatabase.instance.initialize();
    db = AppDatabase.instance.db;
  });

  tearDown(() async {
    PathProviderPlatform.instance = original;
    if (db.isOpen) await db.close();
    final database = path.join(root.path, 'qsm', 'qsm_local.db');
    await databaseFactory.deleteDatabase(database);
    Directory(path.dirname(database)).deleteSync();
    root.deleteSync();
  });

  Future<QsmSession> owner() async {
    final repo = SecurityRepository(db);
    await repo.createOwner(
        username: 'owner',
        displayName: 'Propriétaire de test',
        password: _testPassword);
    return (await repo.login('owner', _testPassword, platform: 'test'))!;
  }

  Future<String> product({double quantity = 0}) async {
    final repo = ProductRepository();
    await repo.save(
        sku: 'T-QSM',
        name: 'Tuyau de test',
        unit: 'm',
        purchasePrice: 10,
        salePrice: 50,
        minStock: 0);
    final id = (await repo.list()).single.id;
    if (quantity > 0)
      await StockRepository()
          .receive(productId: id, locationId: _store, quantity: quantity);
    return id;
  }

  test('Propriétaire unique, permissions, verrouillage et révocation',
      () async {
    final security = SecurityRepository(db);
    expect(await security.setupRequired(), isTrue);
    final session = await owner();
    final stored =
        (await db.query('qsm_users')).single['password_hash'] as String;
    expect(stored, startsWith(r'$2'));
    expect(stored, isNot(contains(_testPassword)));
    await expectLater(
        security.createOwner(
            username: 'other',
            displayName: 'Autre compte',
            password: _testPassword),
        throwsStateError);
    await security.createEmployee(session,
        username: 'lecteur',
        displayName: 'Lecteur',
        password: _testPassword,
        role: 'VIEWER');
    final viewer =
        (await security.login('lecteur', _testPassword, platform: 'test'))!;
    await viewer.check('stock.read');
    await expectLater(viewer.check('cash.manage'), throwsStateError);
    await security.setActive(session, viewer.userId, false);
    await expectLater(viewer.check('stock.read'), throwsStateError);
    for (var i = 0; i < 5; i++) {
      expect(await security.login('owner', 'Essai invalide', platform: 'test'),
          isNull);
    }
    expect(
        await security.login('owner', _testPassword, platform: 'test'), isNull);
    await security.logout(session);
    await expectLater(session.check('users.manage'), throwsStateError);
    final audit = await db.query('qsm_audit_log', orderBy: 'rowid');
    expect(audit.first['previous_hash'], isNull);
    for (var i = 1; i < audit.length; i++)
      expect(audit[i]['previous_hash'], audit[i - 1]['event_hash']);
    await expectLater(db.update('qsm_audit_log', {'action': 'modifiée'}),
        throwsA(isA<DatabaseException>()));
  });

  test(
      'Identification sans doubler le stock, expédition et réceptions partielles',
      () async {
    final session = await owner();
    final id = await product(quantity: 10), stock = StockRepository();
    final trace = StockTraceability(session),
        inventory = InventoryRepository(session);
    final lot = await trace.createLot(id, 'LOT-01',
        expiry: DateTime.now()
            .add(const Duration(days: 3))
            .toIso8601String()
            .split('T')
            .first);
    await trace.identifyStock(
        product: id, location: _store, quantity: 2, lotId: lot, key: 'tag-lot');
    await trace.identifyStock(
        product: id,
        location: _store,
        quantity: 1,
        lotId: lot,
        serial: 'SER-01',
        key: 'tag-serie');
    expect(await stock.balance(id, _store), 10);
    await trace.setThresholds(id, _store, 1, 12, 0);
    expect(await trace.expiries(), isEmpty);
    await trace.setThresholds(id, _store, 2, null, 10);
    final alert = (await db.query('stock_alert_rules')).single;
    expect(alert['minimum_quantity'], 2);
    expect(alert['maximum_quantity'], isNull);
    expect((await trace.expiries()).single['quantity'], 2);
    final transfer = await inventory.openTransfer(
        'TR-01', _store, _depot, {id: 10}, 'transfert');
    await inventory.ship(transfer);
    expect(await stock.balance(id, _store), 0);
    expect(await stock.balance(id, _depot), 0);
    final line =
        (await inventory.transferLines(transfer)).single['id'] as String;
    await inventory.receive(transfer, line, 5, 'partie-1');
    await inventory.receive(transfer, line, 5, 'partie-1');
    expect(await stock.balance(id, _depot), 5);
    await expectLater(
        inventory.receive(transfer, line, 4, 'trop'), throwsStateError);
    await inventory.receive(transfer, line, 3, 'partie-2');
    await inventory.receive(transfer, line, 1, 'partie-lot', lotId: lot);
    final serial = (await trace.serials()).single['id'] as String;
    await inventory.receive(transfer, line, 1, 'partie-serie',
        lotId: lot, serialId: serial);
    expect((await inventory.transfers()).single['status'], 'RECEIVED');
    expect(await stock.balance(id, _depot), 10);
    expect((await trace.serials()).single['current_location_id'], _depot);
  });

  test(
      'Inventaire accepte zéro et demande un motif puis refuse un stock initial périmé',
      () async {
    final session = await owner(), inventory = InventoryRepository(session);
    final id = await product(quantity: 4), stock = StockRepository();
    final count = await inventory.openCount('INV-01', _store, [id], 'inv-1');
    final line = (await inventory.countLines(count)).single['id'] as String;
    await expectLater(inventory.closeCount(count), throwsStateError);
    await inventory.count(count, line, 0, null);
    await expectLater(inventory.closeCount(count), throwsStateError);
    await inventory.count(count, line, 0, 'Rupture constatée au comptage');
    await inventory.closeCount(count);
    expect(await stock.balance(id, _store), 0);
    final stale = await inventory.openCount('INV-02', _store, [id], 'inv-2');
    final staleLine =
        (await inventory.countLines(stale)).single['id'] as String;
    await inventory.count(stale, staleLine, 0, null);
    await inventory.adjustment(
        id, _store, 2, 'Réintégration vérifiée', 'ajust-1');
    await expectLater(inventory.closeCount(stale), throwsStateError);
    expect(await stock.balance(id, _store), 2);
  });

  test('Validation POS atomique, paiement mixte, avoir et rapport consolidé',
      () async {
    final actor = await owner(), id = await product(quantity: 5);
    final sales = SalesRepository(db),
        cash = CashRepository(db),
        pos = PosRepository(actor);
    final contacts = ContactsRepository(actor);
    final party = await contacts.createParty(
        code: 'C-1',
        name: 'Contact de test',
        type: 'COMPANY',
        roles: {'CUSTOMER', 'SUPPLIER'});
    final customer =
        (await sales.searchCustomers('C-1')).single['id'] as String;
    final register = (await cash.registers()).single['id'] as String;
    final cashId = await cash.openSession(
        cashRegisterId: register, openingAmountMinor: 10000);
    final sale = await sales.createDocument(
        number: 'V-16',
        type: 'SALE',
        customerId: customer,
        locationId: _store,
        channel: 'RETAIL',
        paymentMode: 'CASH',
        lines: [SaleLineInput(productId: id, quantity: 2, unitPrice: 50)]);
    await expectLater(
        pos.finalize(
            sale, cashId, [const PosTender('cash', 5000)], 'incomplete'),
        throwsStateError);
    expect(await StockRepository().balance(id, _store), 5);
    expect(await cash.transactions(cashId), isEmpty);
    const payments = [
      PosTender('cash', 6000, cashReceived: 7000),
      PosTender('card', 4000)
    ];
    expect(await pos.finalize(sale, cashId, payments, 'vente-validee'), 1000);
    expect(await pos.finalize(sale, cashId, payments, 'vente-validee'), 1000);
    expect(await cash.transactions(cashId), hasLength(2));
    final line = (await sales.documentLines(sale)).single['id'] as String;
    await pos.customerReturn(
        number: 'R-16',
        lineId: line,
        quantity: 1,
        disposition: 'RESTOCK',
        reason: 'Retour de test',
        method: 'cash',
        key: 'retour',
        cashSession: cashId);
    expect(await StockRepository().balance(id, _store), 4);
    expect(await cash.expectedCashBalance(cashId), 11000);
    expect(
        (await contacts.statement(party))
            .fold<int>(0, (sum, item) => sum + (item['amount'] as int)),
        0);
    final report = await SqliteReportingSource(actor).loadSales(
        period: DateRange(
            from: DateTime.now().subtract(const Duration(days: 1)),
            toExclusive: DateTime.now().add(const Duration(days: 2))));
    expect(report!.netAmountMinor, 5000);
    expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
  });

  test('Dépense avec approbation et décaissement unique', () async {
    final session = await owner(),
        cash = CashRepository(db),
        expenses = ExpenseRepository(session);
    final register = (await cash.registers()).single['id'] as String;
    final cashId = await cash.openSession(
        cashRegisterId: register, openingAmountMinor: 10000);
    final expense = await expenses.submit(
        cashId, 3750, 'Transport', 'Essai livraison', 'depense');
    expect((await expenses.list(cashId)).single['status'], 'PENDING');
    await expectLater(expenses.pay(expense, 'paiement'), throwsStateError);
    expect(await cash.expectedCashBalance(cashId), 10000);
    await expenses.decide(expense, approve: true);
    final paid = await expenses.pay(expense, 'paiement');
    expect(await expenses.pay(expense, 'paiement'), paid);
    expect(await cash.transactions(cashId), hasLength(1));
    expect(await cash.expectedCashBalance(cashId), 6250);
  });

  test('Retour fournisseur contrôle le reçu et crée un avoir unique', () async {
    final session = await owner(),
        id = await product(),
        purchase = PurchaseRepository(db);
    final supplier = await purchase.createSupplier(
        code: 'F-16', name: 'Fournisseur de test');
    final order = await purchase.createPurchaseOrder(
        orderNumber: 'ACH-16',
        supplierId: supplier,
        lines: [
          PurchaseLineInput(
              productId: id, quantity: 3, unitCost: 10, taxRate: 18)
        ]);
    final orderLine =
        (await purchase.orderDetails(order)).single['id'] as String;
    final lot =
        await StockTraceability(session).createLot(id, 'LOT-FOURNISSEUR');
    Future<String> receive() => purchase.receivePurchase(
        purchaseOrderId: order,
        receiptNumber: 'BR-16',
        locationId: _store,
        quantities: {orderLine: 2},
        lotIds: {orderLine: lot},
        actor: session,
        operationKey: 'reception');
    expect(await receive(), await receive());
    expect(await StockRepository().balance(id, _store), 2);
    final returns = SupplierReturnsRepository(session),
        line =
            (await db.query('purchase_receipt_lines')).single['id'] as String;
    await expectLater(
        returns.post('TROP', line, 3, 'Excès', 'trop'), throwsStateError);
    final returned =
        await returns.post('RF-16', line, 1, 'Emballage abîmé', 'retour');
    expect(await returns.post('RF-16', line, 1, 'Emballage abîmé', 'retour'),
        returned);
    expect((await returns.history()).single['credit_minor'], 1180);
    expect(await StockRepository().balance(id, _store), 1);
    expect(
        (await ContactsRepository(session).parties()).single['payable'], -1180);
  });

  testWidgets('Premier démarrage et recherche avec le clavier sur téléphone',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 820);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpWidget(const QsmApp());
    await _ready(tester, find.text('Créer le compte propriétaire'));
    for (final (label, value) in [
      ('Identifiant', 'qsm-test'),
      ('Nom du propriétaire', 'Compte de test'),
      ('Mot de passe', _testPassword),
      ('Confirmer le mot de passe', _testPassword),
    ]) {
      await tester.enterText(find.widgetWithText(TextFormField, label), value);
      await tester.pump();
    }
    await tester.tap(find.text('Créer mon compte'));
    await _ready(tester, find.text('Catalogue des produits'));
    expect(find.text('Stocks avancés'), findsOneWidget);
    expect(find.text('Contacts'), findsOneWidget);
    expect(find.text('Rapports'), findsOneWidget);
    expect(find.text('Administration'), findsOneWidget);

    final search = find.byType(TextField);
    await tester.ensureVisible(search);
    await tester.enterText(search, 'ESSAI-001');
    tester.view.viewInsets = const FakeViewPadding(bottom: 340);
    await tester.pump();
    await tester.ensureVisible(search);
    expect(search.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);

    FocusManager.instance.primaryFocus?.unfocus();
    tester.view.resetViewInsets();
    await tester.pump();
    await tester.ensureVisible(find.text('Rapports'));
    await tester.tap(find.text('Rapports'));
    await _ready(tester, find.text('Alertes de stock'));
    expect(tester.takeException(), isNull);
  });
}

Future<void> _ready(WidgetTester tester, Finder target) async {
  final clock = Stopwatch()..start();
  while (clock.elapsed < const Duration(seconds: 20)) {
    await tester.pump(const Duration(milliseconds: 40));
    if (target.evaluate().isNotEmpty) return;
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  }
  expect(target, findsWidgets);
}
