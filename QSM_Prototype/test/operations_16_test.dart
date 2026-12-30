import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:qsm/data/app_database.dart';
import 'package:qsm/data/cash_repository.dart';
import 'package:qsm/data/commercial_document_repository.dart';
import 'package:qsm/data/contacts_repository.dart';
import 'package:qsm/data/expense_repository.dart';
import 'package:qsm/data/inventory_repository.dart';
import 'package:qsm/data/local_backup_repository.dart';
import 'package:qsm/data/pos_repository.dart';
import 'package:qsm/data/product_repository.dart';
import 'package:qsm/data/product_units_repository.dart';
import 'package:qsm/data/purchase_repository.dart';
import 'package:qsm/data/sales_repository.dart';
import 'package:qsm/data/security_repository.dart';
import 'package:qsm/data/stock_repository.dart';
import 'package:qsm/data/stock_traceability.dart';
import 'package:qsm/data/supplier_returns_repository.dart';
import 'package:qsm/documents/commercial_document_pdf.dart';
import 'package:qsm/main.dart';
import 'package:qsm/models/cash_payment_input.dart';
import 'package:qsm/models/commercial_document.dart';
import 'package:qsm/models/purchase_line_input.dart';
import 'package:qsm/models/sale_line_input.dart';
import 'package:qsm/models/sale_tariff.dart';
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
    root.deleteSync(recursive: true);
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

  test('Les numéros de vente, devis et achats sont générés', () async {
    final actor = await owner(), id = await product();
    final sales = SalesRepository(db);
    final quote = await sales.createDocument(
        type: 'QUOTE',
        lines: [SaleLineInput(productId: id, quantity: 1, unitPrice: 50)]);
    final sale = await sales.createDocument(
        type: 'SALE',
        locationId: _store,
        tariff: SaleTariff.retail,
        paymentMode: 'CASH',
        lines: [SaleLineInput(productId: id, quantity: 1, unitPrice: 50)]);
    final conversionQuote = await sales.createDocument(
        type: 'QUOTE',
        lines: [SaleLineInput(productId: id, quantity: 1, unitPrice: 50)]);
    final convertedSale = await sales.convertQuoteToSale(
        quoteId: conversionQuote,
        locationId: _store,
        channel: 'RETAIL',
        paymentMode: 'CASH');
    final documents = await db.query('sales_documents',
        where: 'id IN (?, ?, ?, ?)',
        whereArgs: [quote, sale, conversionQuote, convertedSale],
        orderBy: 'document_type');
    final quoteNumber = documents
        .singleWhere((row) => row['id'] == quote)['document_number'] as String;
    final saleNumber = documents
        .singleWhere((row) => row['id'] == sale)['document_number'] as String;
    final year = DateTime.now().year;
    expect(quoteNumber, 'DEV-$year-000001');
    expect(saleNumber, 'VTE-$year-000001');
    expect(
        documents.singleWhere(
            (row) => row['id'] == conversionQuote)['document_number'],
        'DEV-$year-000002');
    expect(
        documents.singleWhere(
            (row) => row['id'] == convertedSale)['document_number'],
        'VTE-$year-000002');

    final purchases = PurchaseRepository(db);
    final supplier = await purchases.createSupplier(
        code: 'FOU-AUTO', name: 'Fournisseur auto');
    final order = await purchases.createPurchaseOrder(
        supplierId: supplier,
        lines: [PurchaseLineInput(productId: id, quantity: 2, unitCost: 10)],
        actor: actor);
    expect(
        (await db.query('purchase_orders',
                columns: ['order_number'], where: 'id = ?', whereArgs: [order]))
            .single['order_number'],
        'ACH-$year-000001');
    final line = (await purchases.orderDetails(order)).single;
    await purchases.receivePurchase(
        purchaseOrderId: order,
        locationId: _store,
        quantities: {line['id'] as String: 2},
        actor: actor);
    expect(
        (await purchases.receiptHistory(purchaseOrderId: order))
            .single['receipt_number'],
        'REC-$year-000001');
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

  test('Réservation par emplacement, protection des lots et validation POS',
      () async {
    final actor = await owner();
    final id = await product(quantity: 5);
    final stock = StockRepository();
    final trace = StockTraceability(actor);
    final sales = SalesRepository(db);
    await stock.receive(productId: id, locationId: _depot, quantity: 2);
    final lot = await trace.createLot(id, 'LOT-RES');
    await trace.identifyStock(
        product: id, location: _store, quantity: 5, lotId: lot, key: 'lot');
    for (final serial in ['SER-A', 'SER-B']) {
      await trace.identifyStock(
          product: id,
          location: _store,
          quantity: 1,
          lotId: lot,
          serial: serial,
          key: serial);
    }
    await trace.setThresholds(id, _store, 1, null, 0);

    Future<String> draft(String number, List<double> quantities) =>
        sales.createDocument(
          number: number,
          type: 'SALE',
          locationId: _store,
          channel: 'RETAIL',
          paymentMode: 'CASH',
          lines: [
            for (final quantity in quantities)
              SaleLineInput(productId: id, quantity: quantity, unitPrice: 50),
          ],
        );
    Future<List<num>> levels(String location) async {
      final balance = (await stock.balances())
          .singleWhere((row) => row['location_id'] == location);
      return [
        for (final key in [
          'quantity',
          'reserved_quantity',
          'available_quantity'
        ])
          balance[key] as num
      ];
    }

    final first = await draft('VTE-RES', [2, 2]);
    final other = await draft('VTE-AUTRE', [1, 1]);
    final movements = (await stock.history()).length;
    await sales.reserveStock(first, actor: actor);
    await sales.reserveStock(first, actor: actor);
    expect(await levels(_store), [5, 4, 1]);
    expect(await levels(_depot), [2, 0, 2]);
    final alerts =
        await SqliteReportingSource(actor).loadStockAlerts(locationId: _store);
    expect(alerts!.single.availableQuantityMinor,
        SqliteReportingSource.quantityScale);
    await expectLater(
        sales.reserveStock(other, actor: actor), throwsStateError);
    await expectLater(sales.validateSale(other), throwsStateError);
    await expectLater(
        stock.transfer(
            productId: id,
            fromLocationId: _store,
            toLocationId: _depot,
            quantity: 2),
        throwsStateError);
    await expectLater(
        InventoryRepository(actor)
            .adjustment(id, _store, -2, 'Écart constaté', 'moins-deux'),
        throwsStateError);
    expect(await levels(_store), [5, 4, 1]);
    expect(await stock.history(), hasLength(movements));

    await sales.releaseStock(first, actor: actor);
    await sales.releaseStock(first, actor: actor);
    expect(await levels(_store), [5, 0, 5]);
    await sales.reserveStock(first, actor: actor);
    final reserved = await db.query('sale_stock_reservations');
    expect(reserved.map((row) => row['lot_id']), everyElement(lot));
    final serial =
        reserved.map((row) => row['serial_id']).whereType<String>().single;
    final cash = CashRepository(db);
    final cashId = await cash.openSession(
        cashRegisterId: (await cash.registers()).single['id'] as String,
        openingAmountMinor: 0);
    final pos = PosRepository(actor);
    await expectLater(
        pos.finalize(
            first, cashId, [const PosTender('cash', 100)], 'incomplet'),
        throwsStateError);
    expect(await levels(_store), [5, 4, 1]);
    expect(await cash.transactions(cashId), isEmpty);
    await pos.finalize(
        first, cashId, [const PosTender('cash', 20000)], 'complet');
    expect(await levels(_store), [1, 0, 1]);
    expect(await db.query('sale_stock_reservations'), isEmpty);
    final serials = await trace.serials();
    expect(serials.singleWhere((row) => row['id'] == serial)['status'], 'SOLD');
    expect(serials.singleWhere((row) => row['id'] != serial)['status'],
        'IN_STOCK');
    final audit = await db.query('qsm_audit_log',
        where: 'entity_id = ? AND action LIKE ?',
        whereArgs: [first, 'SALE_STOCK_%'],
        orderBy: 'rowid');
    expect(audit.map((row) => row['action']), [
      'SALE_STOCK_RESERVED',
      'SALE_STOCK_RELEASED',
      'SALE_STOCK_RESERVED',
      'SALE_STOCK_CONSUMED',
    ]);
    expect(
        audit.map((row) => row['actor_user_id']), everyElement(actor.userId));
    expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
  });

  test('Tarifs facultatifs et mise à jour du catalogue', () async {
    final id = await product();
    final products = ProductRepository();
    Future<void> update(
            {({double? wholesale, double? professional})? tariffs}) =>
        products.save(
            id: id,
            sku: 'T-QSM',
            name: 'Tuyau de test',
            unit: 'm',
            purchasePrice: 10,
            salePrice: 50,
            saleTariffs: tariffs,
            minStock: 0);

    expect(
        (await products.list()).single.priceFor(SaleTariff.wholesale), isNull);
    await update(tariffs: (wholesale: 40, professional: 35));
    await update();
    var saved = (await products.list()).single;
    expect(saved.priceFor(SaleTariff.retail), 50);
    expect(saved.priceFor(SaleTariff.wholesale), 40);
    expect(saved.priceFor(SaleTariff.professional), 35);
    await expectLater(update(tariffs: (wholesale: -1, professional: 35)),
        throwsArgumentError);
    await update(tariffs: (wholesale: null, professional: 0));
    saved = (await products.list()).single;
    expect(saved.priceFor(SaleTariff.wholesale), isNull);
    expect(saved.priceFor(SaleTariff.professional), 0);
  });

  test('Le devis, la vente et la facture gardent l’unité et le tarif saisis',
      () async {
    final actor = await owner(), id = await product(quantity: 50);
    final units = ProductUnitsRepository(db);
    final carton = await units.save(
        productId: id, name: 'carton', stockFactor: 20, actor: actor);
    final sales = SalesRepository(db);
    final line = SaleLineInput(
        productId: id, quantity: 1.5, unitPrice: 100.02, conversionId: carton);
    final quote = await sales.createDocument(
        number: 'DEV-U',
        type: 'QUOTE',
        tariff: SaleTariff.professional,
        lines: [line]);
    final changed = await units.save(
        productId: id,
        name: 'carton',
        stockFactor: 12,
        previousId: carton,
        actor: actor);
    expect(changed, isNot(carton));
    await expectLater(
        sales.createDocument(number: 'DEV-U-OBS', type: 'QUOTE', lines: [line]),
        throwsStateError);
    final sale = await sales.convertQuoteToSale(
        quoteId: quote,
        saleNumber: 'VTE-U',
        locationId: _store,
        paymentMode: 'CASH');
    final document = (await sales.listDocuments(type: 'SALE')).single;
    expect(document['pricing_tier'], SaleTariff.professional.code);
    final stored = (await sales.documentLines(sale)).single;
    expect(stored['quantity'], 30);
    expect(stored['entered_quantity'], 1.5);
    expect(stored['entered_unit'], 'carton');
    expect(stored['stock_factor'], 20);
    expect(stored['line_total'], 150.03);

    final cash = CashRepository(db);
    final register = (await cash.registers()).single['id'] as String;
    final session =
        await cash.openSession(cashRegisterId: register, openingAmountMinor: 0);
    await PosRepository(actor)
        .finalize(sale, session, [const PosTender('cash', 15003)], 'vte-u');
    expect(await StockRepository().balance(id, _store), 20);
    final documents = CommercialDocumentRepository(actor);
    await documents
        .saveSettings(const BusinessIdentity(name: 'Quincaillerie test'));
    final invoice = await documents.issue(CommercialDocumentKind.invoice, sale);
    expect(invoice.lines.single[1], '1.5 carton');
    expect(invoice.lines.single[2], '100,02');
    expect(invoice.totals['Total'], 15003);
    expect(invoice.fields['Tarif'], 'Professionnel');
    await expectLater(
        ProductRepository().save(
            id: id,
            sku: 'T-QSM',
            name: 'Tuyau de test',
            unit: 'pièce',
            purchasePrice: 10,
            salePrice: 50,
            minStock: 0),
        throwsStateError);
    expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
  });

  test('La réception et le retour utilisent la conversion de la commande',
      () async {
    final actor = await owner(), id = await product();
    final units = ProductUnitsRepository(db);
    final carton = await units.save(
        productId: id, name: 'carton', stockFactor: 20, actor: actor);
    final purchases = PurchaseRepository(db);
    final supplier = await purchases.createSupplier(
        code: 'FOU-U', name: 'Fournisseur test unités');
    final order = await purchases.createPurchaseOrder(
        orderNumber: 'BC-U',
        supplierId: supplier,
        lines: [
          PurchaseLineInput(
              productId: id,
              quantity: 2,
              unitCost: 140.04,
              conversionId: carton)
        ],
        actor: actor);
    final line = (await purchases.orderDetails(order)).single;
    expect(line['quantity_ordered'], 40);
    expect(line['entered_unit_price'], 140.04);
    await units.remove((await units.list(productId: id)).single, actor: actor);

    Future<String> receive(String number, double quantity) =>
        purchases.receivePurchase(
            purchaseOrderId: order,
            receiptNumber: number,
            locationId: _store,
            quantities: {line['id'] as String: quantity},
            quantitiesInOrderUnits: true,
            actor: actor,
            operationKey: number);
    final firstReceipt = await receive('BR-U-01', 0.5);
    expect(await receive('BR-U-01', 0.5), firstReceipt);
    expect(await StockRepository().balance(id, _store), 10);
    await expectLater(receive('BR-U-FIN-ERR', 2), throwsStateError);
    await receive('BR-U-02', 1.5);
    expect(await StockRepository().balance(id, _store), 40);
    expect((await purchases.purchaseOrders()).single['status'], 'RECEIVED');

    final supplierReturns = SupplierReturnsRepository(actor);
    final received = (await supplierReturns.eligible())
        .singleWhere((row) => row['receipt_id'] == firstReceipt);
    await supplierReturns.post(
        'RET-U', received['id'] as String, 10, 'Retour de test', 'ret-u');
    expect(await StockRepository().balance(id, _store), 30);
    expect((await supplierReturns.history()).single['credit_minor'], 7002);
  });

  test('Vérification locale du chaînage du journal', () async {
    final session = await owner();
    final repo = session.repository;
    final before = await repo.verifyAudit(session);
    expect(before.checked, greaterThan(0));
    expect(before.invalidEvent, isNull);
    await db.insert('qsm_audit_log', {
      'id': 'evenement-de-test-incoherent',
      'action': 'FIXTURE',
      'details_json': '{}',
      'created_at': '2026-01-01T00:00:00.000Z',
      'previous_hash':
          (await db.query('qsm_audit_log', orderBy: 'rowid DESC', limit: 1))
              .single['event_hash'],
      'event_hash': 'empreinte-de-test-invalide',
    });
    final after = await repo.verifyAudit(session);
    expect(after.checked, before.checked);
    expect(after.invalidEvent, 'evenement-de-test-incoherent');
  });

  test('Facture, reçus et avoir gardent les montants et la numérotation',
      () async {
    final session = await owner();
    final id = await product(quantity: 4);
    final sales = SalesRepository(db), cash = CashRepository(db);
    final pos = PosRepository(session);
    final documents = CommercialDocumentRepository(session);
    final register = (await cash.registers()).single['id'] as String;
    final cashId = await cash.openSession(
        cashRegisterId: register, openingAmountMinor: 10000);
    final sale = await sales.createDocument(
        number: 'V-DOC',
        type: 'SALE',
        locationId: _store,
        channel: 'RETAIL',
        paymentMode: 'CASH',
        lines: [SaleLineInput(productId: id, quantity: 2, unitPrice: 50)]);
    await documents.saveSettings(
        const BusinessIdentity(name: 'Quincaillerie Étoile', taxId: 'IFU-01'));
    await expectLater(documents.issue(CommercialDocumentKind.invoice, sale),
        throwsStateError);
    await pos.finalize(
        sale,
        cashId,
        [const PosTender('cash', 6000), const PosTender('card', 4000)],
        'vente');

    final invoices = await Future.wait([
      documents.issue(CommercialDocumentKind.invoice, sale),
      documents.issue(CommercialDocumentKind.invoice, sale),
    ]);
    final invoice = invoices.first;
    expect(invoices.map((item) => item.number), ['FAC-000001', 'FAC-000001']);
    expect(invoice.issuer.currency, 'XOF');
    expect(invoice.totals['Total'], 10000);
    expect(
        String.fromCharCodes(
            (await buildCommercialDocumentPdf(invoice)).take(5)),
        '%PDF-');
    await documents.saveSettings(const BusinessIdentity(name: 'Nouveau nom'));
    expect(
        (await documents.issue(CommercialDocumentKind.invoice, sale))
            .issuer
            .name,
        'Quincaillerie Étoile');

    final movements = await cash.transactions(cashId);
    final first = await documents.issue(
        CommercialDocumentKind.receipt, movements.first['id'] as String);
    final second = await documents.issue(
        CommercialDocumentKind.receipt, movements.last['id'] as String);
    expect(first.number, 'REC-000001');
    expect(second.number, 'REC-000002');
    expect(
        first.totals['Montant reçu']! + second.totals['Montant reçu']!, 10000);

    final line = (await sales.documentLines(sale)).single['id'] as String;
    final returned = await pos.customerReturn(
        lineId: line,
        quantity: 1,
        disposition: 'RESTOCK',
        reason: 'Retour de test',
        method: 'cash',
        key: 'retour',
        cashSession: cashId);
    final returnNumber =
        (await db.query('sale_returns', where: 'id = ?', whereArgs: [returned]))
            .single['number'];
    expect(returnNumber, 'RET-${DateTime.now().year}-000001');
    final credit =
        await documents.issue(CommercialDocumentKind.creditNote, returned);
    expect(credit.number, 'AV-000001');
    expect(credit.fields['Facture'], invoice.number);
    expect(credit.totals['Montant de l’avoir'], 5000);
    expect(await db.query('commercial_documents'), hasLength(4));
  });

  test('Le changement de mot de passe conserve uniquement la session courante',
      () async {
    final current = await owner();
    final security = SecurityRepository(db);
    final other =
        (await security.login('owner', _testPassword, platform: 'test'))!;
    const replacement = 'Nouvelle phrase secrète QSM';
    await security.changePassword(current, _testPassword, replacement);
    await current.check('users.manage');
    await expectLater(other.check('users.manage'), throwsStateError);
    expect(
        await security.login('owner', _testPassword, platform: 'test'), isNull);
    expect(await security.login('owner', replacement, platform: 'test'),
        isNotNull);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('Sauvegarde chiffrée, contrôle du mot de passe et restauration locale',
      () async {
    await db.rawQuery('PRAGMA journal_mode = WAL');
    final actor = await owner();
    final id = await product(quantity: 3);
    final repository = LocalBackupRepository(actor);
    const passphrase = 'Phrase secrète de test uniquement';
    final archive = await repository.create(passphrase);
    expect(String.fromCharCodes(archive.take(13)), startsWith('QSM-BACKUP-1'));
    await expectLater(
        repository.prepareRestore(archive, 'phrase erronée'), throwsStateError);

    await StockRepository()
        .receive(productId: id, locationId: _store, quantity: 7);
    await db.insert('commercial_document_sequences', {
      'kind': 'invoice',
      'last_issued': 9,
    });
    expect(await StockRepository().balance(id, _store), 10);
    final prepared = await repository.prepareRestore(archive, passphrase);
    final previous = repository.previousBackup;
    try {
      await AppDatabase.instance.restore(prepared);
    } finally {
      db = AppDatabase.instance.db;
      await prepared.discard();
    }
    expect(await StockRepository().balance(id, _store), 3);
    expect(await db.query('qsm_sessions'), isEmpty);
    expect(
        (await db.query('commercial_document_sequences')).single['last_issued'],
        9);
    expect(await previous.exists(), isTrue);
    final security = SecurityRepository(db);
    final reconnected =
        await security.login('owner', _testPassword, platform: 'test');
    expect(reconnected, isNotNull);
    expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
    expect((await security.verifyAudit(reconnected!)).invalidEvent, isNull);
  }, timeout: const Timeout(Duration(minutes: 2)));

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

  test('Caisse manuelle : auteur, permission et audit de chaque opération',
      () async {
    final security = SecurityRepository(db);
    final ownerSession = await owner();
    await security.createEmployee(ownerSession,
        username: 'caissier',
        displayName: 'Caissier de test',
        password: _testPassword,
        role: 'CASHIER');
    final cashier =
        (await security.login('caissier', _testPassword, platform: 'test'))!;
    await security.createEmployee(ownerSession,
        username: 'lecteur',
        displayName: 'Lecteur de test',
        password: _testPassword,
        role: 'VIEWER');
    final viewer =
        (await security.login('lecteur', _testPassword, platform: 'test'))!;

    final cash = CashRepository(db);
    final register = (await cash.registers()).single['id'] as String;

    await expectLater(
        cash.openSession(
            cashRegisterId: register, openingAmountMinor: 0, actor: viewer),
        throwsStateError);
    expect(await cash.sessions(), isEmpty);

    final sessionId = await cash.openSession(
        cashRegisterId: register,
        openingAmountMinor: 1000000,
        actor: ownerSession);
    await expectLater(
        cash.recordCashMovement(
            sessionId: sessionId,
            cashRegisterId: register,
            type: 'cash_in',
            amountMinor: 100,
            actor: viewer),
        throwsStateError);
    expect(await cash.transactions(sessionId), isEmpty);

    Future<String> pay(
            int amount, String method, String key) =>
        cash.recordPayment(
            CashPaymentInput(
                cashRegisterId: register,
                sessionId: sessionId,
                paymentMethod: method,
                amountMinor: amount),
            actor: cashier,
            operationKey: key);
    final firstPayment = await pay(250000, 'cash', 'pay-1');
    expect(await pay(250000, 'cash', 'pay-1'), firstPayment);
    expect(await cash.transactions(sessionId), hasLength(1));
    await pay(100000, 'card', 'pay-2');
    await cash.recordCashMovement(
        sessionId: sessionId,
        cashRegisterId: register,
        type: 'cash_in',
        amountMinor: 40000,
        actor: cashier);
    await cash.recordCashMovement(
        sessionId: sessionId,
        cashRegisterId: register,
        type: 'cash_out',
        amountMinor: 30000,
        actor: cashier);

    expect(await cash.expectedCashBalance(sessionId), 1260000);
    await cash.closeSession(
        sessionId: sessionId, countedAmountMinor: 1250000, actor: cashier);
    await expectLater(
        cash.closeSession(
            sessionId: sessionId, countedAmountMinor: 0, actor: cashier),
        throwsStateError);

    final opened = (await db.query('cash_sessions')).single;
    expect(opened['opened_by'], ownerSession.userId);
    expect(opened['closed_by'], cashier.userId);
    expect(opened['expected_amount_minor'], 1260000);
    expect(opened['counted_amount_minor'], 1250000);

    final txns = await db.query('cash_transactions', orderBy: 'rowid');
    expect(txns, hasLength(4));
    expect(txns.map((row) => row['created_by']), everyElement(cashier.userId));

    final audit = await db.query('qsm_audit_log', orderBy: 'rowid');
    final events = {for (final row in audit) row['action']: row};
    for (final action in [
      'CASH_SESSION_OPENED',
      'CASH_PAYMENT_RECORDED',
      'CASH_MOVEMENT_RECORDED',
      'CASH_SESSION_CLOSED',
    ]) {
      expect(events.containsKey(action), isTrue, reason: action);
    }
    expect(
        audit.where((row) => row['action'] == 'CASH_SESSION_CLOSED').length, 1);
    expect(
        events['CASH_SESSION_OPENED']!['actor_user_id'], ownerSession.userId);
    expect(events['CASH_SESSION_CLOSED']!['actor_user_id'], cashier.userId);
    final closedDetails =
        jsonDecode(events['CASH_SESSION_CLOSED']!['details_json'] as String);
    expect(closedDetails['variance_minor'], -10000);
    expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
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

  testWidgets('Création du compte et configuration de l’activité',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 820);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpWidget(const QsmApp());
    await _ready(tester, find.text('Créer le compte propriétaire'));
    expect(find.text('Identifiant'), findsNothing);
    for (final (label, value) in [
      ('Nom du propriétaire', 'Compte de test'),
      ('Mot de passe', _testPassword),
      ('Confirmer le mot de passe', _testPassword),
    ]) {
      await tester.enterText(find.widgetWithText(TextFormField, label), value);
      await tester.pump();
    }
    await tester.ensureVisible(find.text('Créer mon compte'));
    await tester.tap(find.text('Créer mon compte'));
    await _ready(tester, find.text('Valider ma configuration'));
    expect(find.text('Autoriser le mode avancé'), findsNothing);
    await tester.tap(find.text('Activité générale'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Quincaillerie et BTP'));
    await tester.pumpAndSettle();
    expect(find.text('Matériaux'), findsOneWidget);
    expect(find.text('Plomberie'), findsOneWidget);
    expect(find.text('Ciment et liants'), findsNothing);
    await tester.scrollUntilVisible(find.text('Champs produits'), 180,
        scrollable: find.byType(Scrollable).first);
    expect(find.text('Matière'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Ajouter une catégorie'), -180,
        scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('Ajouter une catégorie'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.descendant(
            of: find.byType(AlertDialog), matching: find.byType(TextField)),
        'Fixations');
    await tester.tap(find.text('Appliquer'));
    await tester.pumpAndSettle();
    expect(find.text('Fixations'), findsOneWidget);
    await tester.tap(find.text('Valider ma configuration'));
    await _ready(tester, find.text('Résumé de la configuration'));
    await tester.tap(find.text('Confirmer'));
    await tester.runAsync(() async {
      final row = await AppDatabase.instance.db.query('qsm_settings',
          where: 'key = ?', whereArgs: ['usms_installation_profile']);
      expect(row.single['value'].toString(), contains('"activity":"hardware"'));
      final categories = await AppDatabase.instance.db.query('categories',
          columns: ['name'], where: 'active = 1', orderBy: 'name');
      expect(
          categories.map((row) => row['name']),
          containsAll([
            'Matériaux',
            'Outillage',
            'Plomberie',
            'Électricité',
            'Fixations'
          ]));
      expect(categories.map((row) => row['name']),
          isNot(contains('Ciment et liants')));
      final units = await AppDatabase.instance.db
          .query('activity_units', columns: ['name'], where: 'active = 1');
      expect(units.map((row) => row['name']),
          containsAll(['pièce', 'carton', 'm', 'kg']));
      expect(units.map((row) => row['name']), isNot(contains('m³')));
      final account = (await AppDatabase.instance.db
              .query('qsm_users', columns: ['username', 'display_name']))
          .single;
      expect(account['username'], startsWith('owner-'));
      expect(account['display_name'], 'Compte de test');
    });
    await _ready(tester, find.text('Bonjour, Compte de test'));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 500)));
    await tester.pumpAndSettle();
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
