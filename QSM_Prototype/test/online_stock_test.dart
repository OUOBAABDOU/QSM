import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qsm/core/network/qsm_api_client.dart';
import 'package:qsm/data/online_sales_repository.dart';
import 'package:qsm/screens/online_stock_screen.dart';

void main() {
  testWidgets(
      'Le caissier retrouve le solde actualisé et le filtre de recherche',
      (tester) async {
    final api = _StockApi(role: 'CASHIER');
    final repository = OnlineSalesRepository(api);
    addTearDown(repository.close);
    await repository.signIn('caissier', 'mot-de-passe-test');
    await tester.pumpWidget(
        MaterialApp(home: OnlineStockScreen(repository: repository)));
    await tester.pumpAndSettle();

    expect(find.text('Sac de ciment'), findsOneWidget);
    expect(find.text('10'), findsOneWidget);
    expect(find.byTooltip('Réceptionner CIM-50'), findsNothing);

    api.balance = '8.000000';
    await tester.enterText(find.byType(TextField), 'CIM50');
    await tester.tap(find.byTooltip('Rechercher dans le stock'));
    await tester.pumpAndSettle();
    expect(api.stockQuery, {'q': 'CIM50'});
    expect(find.text('8'), findsOneWidget);

    api.balance = '7.500000';
    await tester.tap(find.byTooltip('Actualiser le stock'));
    await tester.pumpAndSettle();
    expect(find.text('7,5'), findsOneWidget);
  });

  test(
      'Une réception reprend la même clé et la même quantité après redémarrage',
      () async {
    final directory = await Directory.systemTemp.createTemp('qsm-stock-test-');
    addTearDown(() => directory.delete(recursive: true));
    final firstApi = _StockApi(lostResponse: true);
    final first =
        OnlineSalesRepository(firstApi, stateDirectory: () async => directory);
    addTearDown(first.close);
    await first.signIn('Magasinier', 'mot-de-passe-test');
    expect(first.canSell, isFalse);
    expect(first.canReceive, isTrue);
    final row = (await first.stockLevels()).items.single;
    final attempt =
        await first.saveStockReceipt(row, quantity: '20', reason: 'Bon 123');
    await expectLater(
        first.confirmStockReceipt(attempt), throwsA(isA<QsmApiException>()));

    final retryApi = _StockApi();
    final restarted =
        OnlineSalesRepository(retryApi, stateDirectory: () async => directory);
    addTearDown(restarted.close);
    await restarted.signIn('magasinier', 'mot-de-passe-test');
    final pending = (await restarted.pendingStockReceipt())!;
    expect(pending.key, attempt.key);
    expect(pending.request, attempt.request);
    await restarted.confirmStockReceipt(pending);
    expect(retryApi.receiptKey, firstApi.receiptKey);
    expect(retryApi.receiptBody, firstApi.receiptBody);
    expect(await restarted.pendingStockReceipt(), isNull);
  });
}

class _StockApi extends QsmApiClient {
  _StockApi({this.role = 'STOCK_KEEPER', this.lostResponse = false})
      : super('https://qsm.test');

  final String role;
  final bool lostResponse;
  String balance = '10.000000';
  Map<String, String>? stockQuery;
  String? receiptKey;
  Map<String, Object?>? receiptBody;

  @override
  Future<Object?> send(
    String method,
    String path, {
    Map<String, String>? query,
    Map<String, Object?>? body,
    String? token,
    String? idempotencyKey,
  }) async {
    if (path == '/auth/login') {
      return {
        'access_token': 'jeton-test',
        'display_name': 'Compte test',
        'role': role
      };
    }
    expect(token, 'jeton-test');
    if (path == '/stock/levels') {
      expect(method, 'GET');
      stockQuery = query;
      return {
        'locations': [
          {'id': 'magasin', 'name': 'Magasin principal'}
        ],
        'items': [
          {
            'product_id': 'produit',
            'location_id': 'magasin',
            'name': 'Sac de ciment',
            'sku': 'CIM-50',
            'stock_unit': 'sac',
            'location_name': 'Magasin principal',
            'on_hand_qty': balance,
          },
        ],
        'has_more': false,
      };
    }
    expect((method, path), ('POST', '/stock/adjustments'));
    expect(body, {
      'product_id': 'produit',
      'location_id': 'magasin',
      'kind': 'RECEIPT',
      'quantity': '20',
      'reason': 'Bon 123',
    });
    receiptBody = body;
    receiptKey = idempotencyKey;
    if (lostResponse)
      throw const QsmApiException('CONNECTION', 'Réponse perdue');
    return {
      'operation_id': 'reception-test',
      'product_id': 'produit',
      'location_id': 'magasin',
      'on_hand_qty': '30.000000',
    };
  }
}
