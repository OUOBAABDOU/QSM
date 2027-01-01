import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:qsm/data/app_database.dart';
import 'package:qsm/data/cash_repository.dart';
import 'package:qsm/data/delivery_repository.dart';
import 'package:qsm/data/product_repository.dart';
import 'package:qsm/data/purchase_repository.dart';
import 'package:qsm/data/sales_repository.dart';
import 'package:qsm/data/site_repository.dart';
import 'package:qsm/data/stock_repository.dart';
import 'package:qsm/data/supplier_billing_repository.dart';
import 'package:qsm/main.dart';
import 'package:qsm/screens/home_screen.dart';
import 'package:qsm/models/cash_payment_input.dart';
import 'package:qsm/models/delivery_line_input.dart';
import 'package:qsm/models/purchase_line_input.dart';
import 'package:qsm/models/sale_line_input.dart';
import 'package:qsm/models/sale_tariff.dart';
import 'package:qsm/models/site_material_input.dart';
import 'package:qsm/models/supplier_invoice_line_input.dart';
import 'package:sqflite/sqflite.dart';

const _warehouse = 'location_warehouse_main';

class _Documents extends PathProviderPlatform {
  _Documents(this.directory);
  final Directory directory;

  @override
  Future<String?> getApplicationDocumentsPath() async => directory.path;
}

Future<String> _product({double opening = 0}) async {
  final products = ProductRepository();
  await products.save(
      sku: 'QSM-CIM',
      name: 'Ciment',
      unit: 'sac',
      purchasePrice: 5,
      salePrice: 15.5,
      minStock: 0);
  final id = (await products.list()).single.id;
  if (opening > 0) {
    await StockRepository()
        .receive(productId: id, locationId: _warehouse, quantity: opening);
  }
  return id;
}

Future<String> _validatedSale(SalesRepository sales, String product,
    {required double quantity, double price = 100, String? customer}) async {
  final sale = await sales.createDocument(
      number: 'VTE-TEST',
      type: 'SALE',
      channel: 'RETAIL',
      paymentMode: 'CASH',
      locationId: _warehouse,
      customerId: customer,
      lines: [
        SaleLineInput(productId: product, quantity: quantity, unitPrice: price)
      ]);
  await sales.validateSale(sale);
  return sale;
}

Future<void> _ready(WidgetTester tester, Finder finder) async {
  final stopwatch = Stopwatch()..start();
  while (stopwatch.elapsed < const Duration(seconds: 8)) {
    await tester.pump(const Duration(milliseconds: 40));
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

Future<void> _type(WidgetTester tester, String label, String value) async {
  final field = find.widgetWithText(TextFormField, label);
  await tester.ensureVisible(field);
  await tester.enterText(field, value);
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late PathProviderPlatform previous;
  Database? opened;

  setUp(() {
    previous = PathProviderPlatform.instance;
    directory = Directory.systemTemp.createTempSync('qsm-08-test-');
    PathProviderPlatform.instance = _Documents(directory);
    opened = null;
  });

  tearDown(() async {
    PathProviderPlatform.instance = previous;
    if (opened?.isOpen ?? false) await opened!.close();
    final folder = Directory(path.join(directory.path, 'qsm'));
    if (folder.existsSync()) {
      await databaseFactory
          .deleteDatabase(path.join(folder.path, 'qsm_local.db'));
      folder.deleteSync();
    }
    directory.deleteSync();
  });

  Future<Database> open() async {
    await AppDatabase.instance.initialize();
    return opened = AppDatabase.instance.db;
  }

  test('Devis converti puis validé et cumul des lignes contrôlé', () async {
    final db = await open();
    final product = await _product(opening: 10);
    final stock = StockRepository();
    final sales = SalesRepository(db);
    final client = await sales.createCustomer(
        code: 'CLI-01', name: 'Entreprise de test', type: 'COMPANY');
    final quote = await sales.createDocument(
        number: 'DEV-001',
        type: 'QUOTE',
        customerId: client,
        lines: [
          SaleLineInput(
              productId: product,
              quantity: 3,
              unitPrice: 120,
              discountRate: 5,
              taxRate: 18)
        ]);
    expect(await stock.balance(product, _warehouse), 10);
    final converted = await sales.convertQuoteToSale(
        quoteId: quote,
        saleNumber: 'VTE-001',
        locationId: _warehouse,
        channel: 'WHOLESALE',
        paymentMode: 'CREDIT');
    expect(await stock.balance(product, _warehouse), 10);
    expect((await sales.listDocuments(type: 'SALE')).single['grand_total'],
        403.56);
    await sales.validateSale(converted);
    await expectLater(sales.validateSale(converted), throwsStateError);
    expect(await stock.balance(product, _warehouse), 7);

    final excessive = await sales.createDocument(
        number: 'VTE-002',
        type: 'SALE',
        channel: 'RETAIL',
        paymentMode: 'CASH',
        locationId: _warehouse,
        lines: [
          SaleLineInput(productId: product, quantity: 4, unitPrice: 3),
          SaleLineInput(productId: product, quantity: 4, unitPrice: 2),
        ]);
    await expectLater(sales.validateSale(excessive), throwsStateError);
    expect(await stock.balance(product, _warehouse), 7);
    expect(await stock.history(locationId: _warehouse), hasLength(2));
    expect(
        (await sales.listDocuments(type: 'SALE', status: 'DRAFT')).single['id'],
        excessive);
  });

  test(
      'Caisse calcule le reste dû et clôture seulement les mouvements en espèces',
      () async {
    final db = await open();
    final product = await _product(opening: 2);
    final sales = SalesRepository(db);
    final customer =
        await sales.createCustomer(code: 'CLI-02', name: 'Client de test');
    final sale = await _validatedSale(sales, product,
        quantity: 1, price: 190.05, customer: customer);
    final cash = CashRepository(db);
    final register = (await cash.registers()).single['id'] as String;
    final session = await cash.openSession(
        cashRegisterId: register, openingAmountMinor: 10000);
    await expectLater(
        cash.openSession(cashRegisterId: register, openingAmountMinor: 0),
        throwsStateError);
    Future<String> payment(int amount, String method, {int? visibleBalance}) =>
        cash.recordPayment(
            CashPaymentInput(
                saleId: sale,
                cashRegisterId: register,
                sessionId: session,
                paymentMethod: method,
                amountMinor: amount),
            remainingAmount: visibleBalance);

    await payment(5000, 'cash');
    expect((await cash.receivableSales()).single['remaining_minor'], 14005);
    await expectLater(
        payment(14006, 'card', visibleBalance: 19005), throwsStateError);
    await payment(14005, 'card');
    expect(await cash.receivableSales(), isEmpty);
    await cash.recordCashMovement(
        sessionId: session,
        cashRegisterId: register,
        type: 'cash_out',
        amountMinor: 500);
    expect(await cash.expectedCashBalance(session), 14500);
    await cash.closeSession(sessionId: session, countedAmountMinor: 14475);
    final closed = (await cash.sessions()).single;
    expect(closed['expected_amount_minor'], 14500);
    expect(closed['counted_amount_minor'], 14475);
    expect(
        (await cash.transactions(session))
            .where((row) => row['customer_id'] == customer),
        hasLength(2));
    await expectLater(payment(1, 'cash'), throwsStateError);
    expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
  });

  test(
      'Livraisons partielles avec reprise contrôlée et sans nouvelle sortie de stock',
      () async {
    final db = await open();
    final product = await _product(opening: 12);
    final sales = SalesRepository(db);
    final sale = await _validatedSale(sales, product, quantity: 8);
    final line = (await sales.documentLines(sale)).single['id'] as String;
    final deliveries = DeliveryRepository(db);
    final partner = await deliveries.createPartner(
        type: 'INTERNAL_DRIVER', name: 'Livreur de test');
    Future<String> dispatch(String number, double amount) =>
        deliveries.createDelivery(
            number: number,
            saleDocumentId: sale,
            address: 'Adresse de test',
            partnerId: partner,
            lines: [DeliveryLineInput(saleLineId: line, quantity: amount)]);
    final partial = await dispatch('BL-001', 5);
    await expectLater(dispatch('BL-REFUS', 4), throwsStateError);
    await deliveries.changeStatus(deliveryId: partial, newStatus: 'IN_TRANSIT');
    await deliveries.changeStatus(deliveryId: partial, newStatus: 'FAILED');
    final replacement = await dispatch('BL-002', 8);
    await expectLater(
        deliveries.changeStatus(deliveryId: partial, newStatus: 'PREPARING'),
        throwsStateError);
    await deliveries.changeStatus(
        deliveryId: replacement, newStatus: 'CANCELLED');
    await deliveries.changeStatus(deliveryId: partial, newStatus: 'PREPARING');
    await deliveries.changeStatus(deliveryId: partial, newStatus: 'IN_TRANSIT');
    await deliveries.changeStatus(
        deliveryId: partial,
        newStatus: 'DELIVERED',
        receivedBy: 'Réception de test');
    expect((await deliveries.deliveryHistory(partial)).last['new_status'],
        'DELIVERED');
    expect((await deliveries.availableLines(sale)).single['remaining'], 3);
    await dispatch('BL-003', 3);
    expect(await deliveries.availableLines(sale), isEmpty);
    expect(await StockRepository().balance(product, _warehouse), 4);
    expect(await StockRepository().history(productId: product), hasLength(2));
  });

  test(
      'Affectation, consommation et retour de chantier ajustent les bons soldes',
      () async {
    final db = await open();
    final product = await _product(opening: 20);
    final site = SiteRepository(db);
    final id = await site.createSite(code: 'CH-01', name: 'Chantier de test');
    SiteMaterialInput movement(double quantity) => SiteMaterialInput(
        productId: product,
        stockLocationId: _warehouse,
        quantity: quantity,
        unitCost: 4);
    await site.dispatchMaterial(siteId: id, input: movement(8));
    await site.recordConsumption(
        siteId: id, productId: product, quantity: 3, unitCost: 4);
    expect(await StockRepository().balance(product, _warehouse), 12);
    await site.returnMaterial(siteId: id, input: movement(2));
    await expectLater(
        site.recordConsumption(siteId: id, productId: product, quantity: 4),
        throwsStateError);
    expect(await StockRepository().balance(product, _warehouse), 14);
    expect((await site.siteBalances(id)).single['available_quantity'], 3);
    expect(await site.siteHistory(id), hasLength(3));
    expect(await site.estimatedSiteCost(id), 24);
    await site.setSiteStatus(id, 'COMPLETED');
    await expectLater(
        site.returnMaterial(siteId: id, input: movement(1)), throwsStateError);
  });

  test('Achats 0.8 garde la réception existante et suit le solde fournisseur',
      () async {
    final db = await open();
    final product = await _product();
    final purchase = PurchaseRepository(db);
    final billing = SupplierBillingRepository(db);
    final supplier = await purchase.createSupplier(
        code: 'FOUR-01', name: 'Fournisseur de test');
    final order = await purchase.createPurchaseOrder(
        orderNumber: 'ACH-01',
        supplierId: supplier,
        destinationLocationId: _warehouse,
        lines: [
          PurchaseLineInput(
              productId: product, quantity: 10, unitCost: 5, taxRate: 18)
        ]);
    final line = (await purchase.orderDetails(order)).single;
    expect(line['tax_rate'], 18);
    await purchase.receivePurchase(
        purchaseOrderId: order,
        receiptNumber: 'BR-01',
        locationId: _warehouse,
        quantities: {line['id'] as String: 4},
        receivedBy: 'Réception de test');
    final receiptLine = (await db.query('purchase_receipt_lines')).single;
    expect(receiptLine['stock_movement_id'],
        (await StockRepository().history()).single.id);
    final invoice = await billing.createInvoice(
        invoiceNumber: 'FF-01',
        supplierId: supplier,
        purchaseOrderId: order,
        invoiceDate: '2026-12-08',
        lines: [
          SupplierInvoiceLineInput(
              productId: product,
              description: 'Ciment',
              quantity: 10,
              unitPrice: 5,
              taxRate: 18)
        ]);
    expect((await billing.invoices()).single['total_minor'], 5900);
    await billing.recordPayment(
        invoiceId: invoice, amountMinor: 2000, paymentMethod: 'bank_transfer');
    expect((await billing.supplierBalances()).single['balance_minor'], 3900);
    await expectLater(
        billing.recordPayment(
            invoiceId: invoice, amountMinor: 3901, paymentMethod: 'cash'),
        throwsStateError);
    await billing.recordPayment(
        invoiceId: invoice, amountMinor: 3900, paymentMethod: 'cash');
    expect((await billing.invoices()).single['status'], 'PAID');
    expect((await billing.supplierBalances()).single['balance_minor'], 0);
    expect(await billing.payments(invoice), hasLength(2));
    expect(await db.query('purchase_audit_events'), hasLength(6));
    expect(await StockRepository().balance(product, _warehouse), 4);
  });

  testWidgets('Tarifs, conversion et encaissement depuis les écrans QSM',
      (tester) async {
    await tester.runAsync(() async {
      await open();
      await _product(opening: 2);
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(const QsmApp(initialScreen: HomeScreen()));
    await _ready(tester, find.text('QSM-CIM'));
    await _tap(tester, find.byTooltip('Modifier'));
    await _ready(tester, find.text('Conversions d’unités'));
    await _type(tester, 'Prix de gros', '12,25');
    await _type(tester, 'Prix professionnel', '9,50');
    await _tap(tester, find.text('Conversions d’unités'));
    await _ready(tester, find.text('Ajouter une conversion'));
    await _tap(tester, find.text('Ajouter une conversion'));
    await tester.pumpAndSettle();
    await _type(tester, 'Nom de l’unité (ex. carton)', 'carton');
    await _type(tester, 'Quantité en unité de stock', '2');
    await _tap(tester, find.text('Enregistrer'));
    await _ready(tester, find.text('1 carton = 2 sac'));
    await _tap(tester, find.byType(BackButton));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Enregistrer'));
    await _ready(tester, find.text('QSM-CIM').hitTestable());
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Ventes'));
    await _ready(tester, find.text('Nouvelle vente'));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Nouvelle vente'));
    await tester.pumpAndSettle();
    final saleNumber = 'VTE-${DateTime.now().year}-000001';

    double suggestedPrice() => double.parse(tester
        .widget<TextField>(find.descendant(
            of: find.widgetWithText(TextFormField, 'Prix unitaire'),
            matching: find.byType(TextField)))
        .controller!
        .text);
    expect(suggestedPrice(), 15.5);
    final tariff = find.widgetWithText(
        DropdownButtonFormField<SaleTariff>, 'Tarif de vente');
    await _tap(tester, tariff);
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Gros').hitTestable().last);
    await tester.pumpAndSettle();
    expect(suggestedPrice(), 12.25);
    await _tap(tester,
        find.widgetWithText(DropdownButtonFormField<String>, 'Unité de vente'));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('carton').hitTestable().last);
    await tester.pumpAndSettle();
    expect(suggestedPrice(), 24.5);
    await _tap(tester, tariff);
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Professionnel').hitTestable().last);
    await tester.pumpAndSettle();
    expect(suggestedPrice(), 19);
    await _type(tester, 'Prix unitaire', '15,50');
    await _tap(tester, find.text('Enregistrer'));
    final sale = find.widgetWithText(ListTile, saleNumber);
    await _ready(tester, sale);
    await tester.pumpAndSettle();
    await _tap(tester, sale);
    await _ready(tester, find.text('Valider la vente'));
    expect(find.text('1 carton'), findsOneWidget);
    expect(find.textContaining('Tarif · Professionnel'), findsOneWidget);
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Réserver le stock'));
    await _ready(tester, find.text('Réserver').hitTestable());
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Réserver'));
    await _ready(
        tester,
        find
            .descendant(
                of: sale, matching: find.textContaining('Stock réservé'))
            .hitTestable());
    await tester.pumpAndSettle();

    await _tap(tester, find.byType(BackButton));
    tester.view.physicalSize = const Size(360, 820);
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Stocks'));
    await _ready(tester,
        find.textContaining('Physique 2 sac · Réservé 2 · Disponible 0'));
    await _tap(tester, find.byType(BackButton));
    tester.view.physicalSize = const Size(1280, 900);
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Ventes'));
    await _ready(tester, sale);
    await tester.pumpAndSettle();
    await _tap(tester, sale);
    await _ready(tester, find.text('Libérer le stock'));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Valider la vente'));
    await _ready(tester, find.text('Valider'));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Valider'));
    await _ready(tester, find.textContaining('Vente · Validée'));
    await tester.pumpAndSettle();
    expect(
      await tester.runAsync(() async {
        final product = (await ProductRepository().list()).single;
        return StockRepository().balance(product.id, _warehouse);
      }),
      0,
    );

    await _tap(tester, find.byType(BackButton));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Caisse'));
    await _ready(tester, find.text('Ouvrir une session'));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Ouvrir une session'));
    await tester.pumpAndSettle();
    await _type(tester, 'Fond de caisse', '10');
    await _tap(tester, find.text('Ouvrir'));
    final session = find.widgetWithText(ListTile, 'Caisse principale');
    await _ready(tester, session);
    await tester.pumpAndSettle();
    await _tap(tester, session);
    await _ready(tester, find.text('Encaisser'));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Encaisser'));
    await _ready(tester, find.text('Paiement libre').hitTestable());
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Paiement libre').hitTestable());
    await tester.pumpAndSettle();
    await _tap(
        tester, find.textContaining('$saleNumber · reste 15,50').hitTestable());
    await tester.pumpAndSettle();
    await _type(tester, 'Montant encaissé', '15,50');
    await _tap(tester, find.text('Enregistrer'));
    await _ready(tester, find.textContaining('Espèces théoriques  25,50'));
    expect(
        await tester.runAsync(() => CashRepository(opened!).receivableSales()),
        isEmpty);
    expect(tester.takeException(), isNull);
  });
}
