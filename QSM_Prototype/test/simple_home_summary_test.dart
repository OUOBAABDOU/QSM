import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:qsm/data/app_database.dart';
import 'package:qsm/data/experience_repository.dart';
import 'package:qsm/data/product_repository.dart';
import 'package:qsm/data/sales_repository.dart';
import 'package:qsm/data/security_repository.dart';
import 'package:qsm/data/stock_repository.dart';
import 'package:qsm/models/sale_line_input.dart';
import 'package:qsm/screens/simple_home.dart';

class _Documents extends PathProviderPlatform {
  _Documents(this.root);
  final Directory root;

  @override
  Future<String?> getApplicationDocumentsPath() async => root.path;
}

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 200; i++) {
    await tester.pump(const Duration(milliseconds: 30));
    if (finder.evaluate().isNotEmpty) return;
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
  }
  expect(finder, findsWidgets);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Le retour à l’accueil actualise les ventes du jour',
      (tester) async {
    final previous = PathProviderPlatform.instance;
    final root = Directory.systemTemp.createTempSync('qsm-home-summary-');
    PathProviderPlatform.instance = _Documents(root);
    try {
      late QsmSession session;
      late String product;
      await tester.runAsync(() async {
        await AppDatabase.instance.initialize();
        final db = AppDatabase.instance.db;
        final repository = SecurityRepository(db);
        await repository.createOwner(
            username: 'test',
            displayName: 'Test',
            password: 'Phrase de test locale');
        session = (await repository.login('test', 'Phrase de test locale',
            platform: 'test'))!;
        await ProductRepository().save(
            sku: 'TEST',
            name: 'Article test',
            unit: 'pièce',
            purchasePrice: 1,
            salePrice: 2,
            minStock: 0);
        product = (await ProductRepository().list()).single.id;
        await StockRepository().receive(
            productId: product,
            locationId: 'location_warehouse_main',
            quantity: 1);
      });
      await tester.pumpWidget(MaterialApp(
          home: Builder(
              builder: (context) => Scaffold(
                      body: SimpleHome(
                    session: session,
                    profile: const InstallationProfile(),
                    onAction: (id) async {
                      await Navigator.of(context).push(MaterialPageRoute<void>(
                          builder: (routeContext) => Scaffold(
                                body: TextButton(
                                  onPressed: () =>
                                      Navigator.of(routeContext).pop(),
                                  child: const Text('Terminer la vente test'),
                                ),
                              )));
                    },
                  )))));
      await _waitFor(tester, find.text('0,00 XOF'));
      await tester.tap(find.text('Vendre'));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        final sales = SalesRepository(AppDatabase.instance.db);
        final sale = await sales.createDocument(
            number: 'V',
            type: 'SALE',
            channel: 'RETAIL',
            paymentMode: 'CASH',
            locationId: 'location_warehouse_main',
            lines: [
              SaleLineInput(productId: product, quantity: 1, unitPrice: 2)
            ]);
        await sales.validateSale(sale);
      });
      await tester.tap(find.text('Terminer la vente test'));
      await _waitFor(tester, find.text('2,00 XOF'));
      await tester.pumpWidget(const SizedBox());
    } finally {
      await tester.runAsync(() async {
        if (AppDatabase.instance.isOpen) await AppDatabase.instance.db.close();
        await root.delete(recursive: true);
      });
      PathProviderPlatform.instance = previous;
    }
  });
}
