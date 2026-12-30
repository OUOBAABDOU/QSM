import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:qsm/data/app_database.dart';
import 'package:qsm/data/cash_repository.dart';
import 'package:qsm/data/product_repository.dart';
import 'package:qsm/data/purchase_repository.dart';
import 'package:qsm/data/sales_repository.dart';
import 'package:qsm/data/stock_repository.dart';
import 'package:qsm/models/cash_payment_input.dart';
import 'package:qsm/models/purchase_line_input.dart';
import 'package:qsm/models/sale_line_input.dart';

class _TemporaryDocuments extends PathProviderPlatform {
  _TemporaryDocuments(this.root);
  final Directory root;

  @override
  Future<String?> getApplicationDocumentsPath() async => root.path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Recette Commerce stock, vente à crédit, caisse et réouverture',
      () async {
    final previous = PathProviderPlatform.instance;
    final root = await Directory.systemTemp.createTemp('qsm-recette-commerce-');
    PathProviderPlatform.instance = _TemporaryDocuments(root);
    try {
      await AppDatabase.instance.initialize();
      final db = AppDatabase.instance.db;
      const location = 'location_warehouse_main';
      final products = ProductRepository();
      await products.save(
        sku: 'REC-CIM',
        name: 'Ciment de recette',
        unit: 'pièce',
        purchasePrice: 100,
        salePrice: 150,
        minStock: 0,
      );
      final product = (await products.list()).single.id;
      final stock = StockRepository();
      expect(await stock.balance(product, location), 0);

      final purchases = PurchaseRepository(db);
      final supplier = await purchases.createSupplier(
          code: 'REC-F', name: 'Fournisseur fictif');
      final order = await purchases.createPurchaseOrder(
        orderNumber: 'REC-ACH',
        supplierId: supplier,
        destinationLocationId: location,
        lines: [
          PurchaseLineInput(productId: product, quantity: 40, unitCost: 100)
        ],
      );
      await expectLater(
        purchases.createPurchaseOrder(
          orderNumber: 'rec-ach',
          supplierId: supplier,
          lines: [
            PurchaseLineInput(productId: product, quantity: 1, unitCost: 100)
          ],
        ),
        throwsA(isA<StateError>().having(
          (error) => error.message,
          'message',
          'Cette référence de commande existe déjà.',
        )),
      );
      final orderLine =
          (await purchases.orderDetails(order)).single['id'] as String;
      await purchases.receivePurchase(
        purchaseOrderId: order,
        receiptNumber: 'REC-BR',
        locationId: location,
        quantities: {orderLine: 40},
      );
      expect(await stock.balance(product, location), 40);

      final sales = SalesRepository(db);
      final customer =
          await sales.createCustomer(code: 'REC-C', name: 'Client fictif');
      final sale = await sales.createDocument(
        number: 'REC-VTE',
        type: 'SALE',
        channel: 'RETAIL',
        paymentMode: 'CREDIT',
        locationId: location,
        customerId: customer,
        lines: [SaleLineInput(productId: product, quantity: 3, unitPrice: 150)],
      );
      await sales.validateSale(sale);
      expect(await stock.balance(product, location), 37);
      expect(
          (await sales.listDocuments(type: 'SALE')).single['grand_total'], 450);

      final cash = CashRepository(db);
      final register = (await cash.registers()).single['id'] as String;
      final session = await cash.openSession(
          cashRegisterId: register, openingAmountMinor: 10000);
      await cash.recordPayment(CashPaymentInput(
        saleId: sale,
        cashRegisterId: register,
        sessionId: session,
        paymentMethod: 'cash',
        amountMinor: 20000,
      ));
      expect((await cash.receivableSales()).single['remaining_minor'], 25000);
      expect(await cash.expectedCashBalance(session), 30000);
      await cash.closeSession(sessionId: session, countedAmountMinor: 29900);
      final closed = (await cash.sessions()).single;
      expect(closed['expected_amount_minor'], 30000);
      expect(closed['counted_amount_minor'], 29900);

      await db.close();
      await AppDatabase.instance.initialize();
      final reopened = AppDatabase.instance.db;
      expect(await stock.balance(product, location), 37);
      expect(
          (await SalesRepository(reopened).listDocuments(type: 'SALE'))
              .single['id'],
          sale);
      expect(
          (await CashRepository(reopened).receivableSales())
              .single['remaining_minor'],
          25000);
      await reopened.close();
    } finally {
      if (AppDatabase.instance.isOpen) await AppDatabase.instance.db.close();
      PathProviderPlatform.instance = previous;
      await root.delete(recursive: true);
    }
  });
}
