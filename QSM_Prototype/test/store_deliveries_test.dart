import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:qsm/data/app_database.dart';
import 'package:qsm/data/cash_repository.dart';
import 'package:qsm/data/delivery_repository.dart';
import 'package:qsm/data/mobile_store_access.dart';
import 'package:qsm/data/mobile_store_api.dart';
import 'package:qsm/data/mobile_store_protocol.dart';
import 'package:qsm/data/product_repository.dart';
import 'package:qsm/data/sales_repository.dart';
import 'package:qsm/data/security_repository.dart';
import 'package:qsm/data/shared_store_documents.dart';
import 'package:qsm/data/stock_repository.dart';
import 'package:qsm/data/store_offline_stock.dart';
import 'package:qsm/data/store_operation_queue.dart';
import 'package:qsm/models/cash_payment_input.dart';
import 'package:qsm/models/delivery_line_input.dart';
import 'package:qsm/models/sale_line_input.dart';
import 'package:uuid/uuid.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.directory);
  final String directory;

  @override
  Future<String?> getApplicationDocumentsPath() async => directory;

  @override
  Future<String?> getApplicationSupportPath() async => directory;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Les livraisons et le document de vente se partagent avec le magasin',
      () async {
    final original = PathProviderPlatform.instance;
    final directory = Directory.systemTemp.createTempSync('qsm-delivery-test-');
    PathProviderPlatform.instance = _Paths(directory.path);
    final app = AppDatabase.instance;
    try {
      await app.initialize();
      final db = app.db;
      final security = SecurityRepository(db);
      const password = 'Mot-de-passe-test-QSM';
      await security.createOwner(
          username: 'owner', displayName: 'Propriétaire', password: password);
      final owner =
          (await security.login('owner', password, platform: 'test'))!;
      await security.createEmployee(owner,
          username: 'cashier',
          displayName: 'Caissier',
          password: password,
          role: 'CASHIER');
      await security.createEmployee(owner,
          username: 'keeper',
          displayName: 'Magasinier',
          password: password,
          role: 'STOCK_KEEPER');

      final products = ProductRepository(executor: db);
      await products.save(
        sku: 'CIM-LIV',
        name: 'Sac de ciment livraison',
        unit: 'sac',
        purchasePrice: 0,
        salePrice: 5500,
        minStock: 0,
      );
      final product = (await products.list()).single;
      const location = 'location_store_main';
      await StockRepository().receive(
          productId: product.id,
          locationId: location,
          quantity: 2,
          actor: owner);
      final host = await MobileStoreAccess.configure(owner,
          name: 'Magasin livraison',
          address: 'https://127.0.0.1:8647',
          fingerprint: List.filled(64, 'a').join());
      final store = host['store_id'] as String;
      final api = MobileStoreApi(db);
      final cashierAccess = mobileObject(await api.dispatch(
              'POST', '/auth/login',
              address: '192.168.43.1',
              body: {'login': 'cashier', 'password': password}))['access_token']
          as String;
      final invitation = await db.transaction((txn) async =>
          MobileStoreAccess.invite(
              txn, await MobileStoreAccess.owner(txn, owner), 'cashier'));
      final peer = const Uuid().v4();
      await api
          .dispatch('POST', '/devices/associate', token: cashierAccess, body: {
        'device_id': peer,
        'name': 'Caisse livraison',
        'code': invitation['code'],
        'expected_store_id': store,
      });
      final peerAccess = mobileObject(await api.dispatch(
          'POST', '/devices/$peer/sync-access',
          token: cashierAccess, body: {'store_id': store}))['token'] as String;
      final keeperAccess = mobileObject(await api.dispatch(
              'POST', '/auth/login',
              address: '192.168.43.2',
              body: {'login': 'keeper', 'password': password}))['access_token']
          as String;
      final keeperPeer = const Uuid().v4();
      final keeperInvitation = await db.transaction((txn) async =>
          MobileStoreAccess.invite(
              txn, await MobileStoreAccess.owner(txn, owner), 'keeper'));
      await api
          .dispatch('POST', '/devices/associate', token: keeperAccess, body: {
        'device_id': keeperPeer,
        'name': 'Tablette magasin',
        'code': keeperInvitation['code'],
        'expected_store_id': store,
      });
      final keeperSync = mobileObject(await api.dispatch(
          'POST', '/devices/$keeperPeer/sync-access',
          token: keeperAccess, body: {'store_id': store}))['token'] as String;

      final ownerAccess = mobileObject(await api.dispatch('POST', '/auth/login',
              address: '192.168.43.9',
              body: {'login': 'owner', 'password': password}))['access_token']
          as String;
      final hostAccess = mobileObject(await db.transaction((txn) async =>
          MobileStoreAccess.token(
              txn, await MobileStoreAccess.owner(txn, owner),
              deviceId: owner.deviceId)))['token'] as String;
      Future<List<Object?>> publishHostRegisters() async =>
          (await api.dispatch('PUT', '/devices/${owner.deviceId}/offline-stock',
              token: hostAccess,
              body: {
                'store_id': store,
                'registers': [
                  {
                    'register_id': 'cash_register_main',
                    'name': 'Caisse',
                    'location_id': location,
                  }
                ],
              })) as List<Object?>;
      var published = await publishHostRegisters();
      await db.transaction(
          (txn) => StoreOfflineStock.cache(txn, owner.deviceId, published));
      await api.dispatch('POST', '/offline-stock/grants',
          token: ownerAccess,
          key: 'grant-host-sale',
          body: {
            'device_id': owner.deviceId,
            'register_id': 'cash_register_main',
            'product_id': product.id,
            'location_id': location,
            'quantity': '1',
          });
      published = await publishHostRegisters();
      await db.transaction(
          (txn) => StoreOfflineStock.cache(txn, owner.deviceId, published));

      final cash = CashRepository(db);
      final cashSession = await cash.openSession(
          cashRegisterId: 'cash_register_main', openingAmountMinor: 0);
      final sales = SalesRepository(db);
      final saleId = await sales.createDocument(
        number: 'VTE-LIV-001',
        type: 'SALE',
        locationId: location,
        channel: 'RETAIL',
        paymentMode: 'CASH',
        lines: [
          SaleLineInput(productId: product.id, quantity: 1, unitPrice: 5500),
        ],
      );
      await sales.validateSale(saleId, share: false);
      await db.transaction((txn) => StoreOperationQueue.recordSale(
          txn, saleId, owner.userId,
          registerId: 'cash_register_main'));
      await cash.recordPayment(
          CashPaymentInput(
            saleId: saleId,
            cashRegisterId: 'cash_register_main',
            sessionId: cashSession,
            paymentMethod: 'cash',
            amountMinor: 550000,
          ),
          actor: owner,
          operationKey: 'livraison-test');
      final saleOperation = mobileObject(jsonDecode((await db.query(
              'qsm_outgoing_operations',
              where: "kind = 'SALE'",
              limit: 1))
          .single['payload'] as String));
      expect(mobileObject(saleOperation['document'])['id'], saleId);
      final saleLine =
          (await sales.documentLines(saleId)).single['id'] as String;

      final deliveries = DeliveryRepository(db);
      final deliveryId = await deliveries.createDelivery(
        number: 'LIV-001',
        saleDocumentId: saleId,
        address: 'Marché central',
        lines: [DeliveryLineInput(saleLineId: saleLine, quantity: 1)],
        createdBy: owner.userId,
      );
      await deliveries.changeStatus(
          deliveryId: deliveryId,
          newStatus: 'IN_TRANSIT',
          eventBy: owner.userId);

      final outgoing = await db.query('qsm_outgoing_operations',
          where: "kind = 'DELIVERY'", orderBy: 'rowid');
      expect(outgoing, hasLength(2));
      final payload =
          mobileObject(jsonDecode(outgoing.last['payload'] as String));
      final shared = mobileObject(payload['delivery']);
      expect(mobileObject(shared['sale_document'])['id'], saleId);
      expect((shared['lines'] as List), hasLength(1));
      expect((shared['events'] as List), hasLength(2));

      Future<Object?> send(MobileRow operation) =>
          api.dispatch('POST', '/devices/$peer/operations',
              token: peerAccess, body: {'store_id': store, ...operation});

      final accepted = await send(payload);
      expect(await send(payload), accepted);
      await expectLater(
          send({
            ...payload,
            'id': const Uuid().v4(),
            'stock': [
              {
                'product_id': product.id,
                'location_id': location,
                'quantity': '-1',
              }
            ],
          }),
          throwsA(isA<MobileStoreError>()
              .having((error) => error.code, 'code', 'INVALID_REQUEST')));
      await expectLater(
          api.dispatch('POST', '/devices/$keeperPeer/operations',
              token: keeperSync,
              body: {
                'store_id': store,
                'id': const Uuid().v4(),
                'kind': 'DELIVERY',
                'reference': 'LIV-REFUS',
                'stock': <Object>[],
                'payments': <Object>[],
                'delivery': payload['delivery'],
              }),
          throwsA(isA<MobileStoreError>()));

      final delivery = (await db
              .query('deliveries', where: 'id = ?', whereArgs: [deliveryId]))
          .single;
      expect(delivery['status'], 'IN_TRANSIT');
      expect(
          await db.query('delivery_events',
              where: 'delivery_id = ?', whereArgs: [deliveryId]),
          hasLength(2));
      final event = (await db.query('qsm_mobile_events',
              where: 'id = ?', whereArgs: [payload['id']]))
          .single;
      expect(mobileObject(jsonDecode(event['operation'] as String))['kind'],
          'DELIVERY');

      // A sale document received from another device is stored as shared and
      // stays out of the local receivables.
      final remote = <String, Object?>{
        'id': 'sale-remote-1',
        'document_number': 'VTE-REMOTE-1',
        'document_type': 'SALE',
        'status': 'VALIDATED',
        'sale_channel': 'RETAIL',
        'payment_mode': 'CASH',
        'customer_id': null,
        'location_id': location,
        'document_date': '2026-12-16T10:00:00.000Z',
        'valid_until': null,
        'subtotal_minor': 550000,
        'discount_total_minor': 0,
        'tax_total_minor': 0,
        'grand_total_minor': 550000,
        'notes': null,
        'created_by': 'Caissier',
        'validated_at': '2026-12-16T10:00:00.000Z',
        'credit_due_on': null,
        'created_at': '2026-12-16T09:59:00.000Z',
        'updated_at': '2026-12-16T10:00:00.000Z',
        'lines': [
          {
            'id': 'line-remote-1',
            'product_id': product.id,
            'quantity': 1,
            'unit_price_minor': 550000,
            'discount_rate': 0,
            'tax_rate': 0,
            'line_subtotal_minor': 550000,
            'line_discount_minor': 0,
            'line_tax_minor': 0,
            'line_total_minor': 550000,
            'entered_unit': null,
            'entered_quantity': null,
            'entered_unit_price_minor': null,
            'stock_factor': 1,
          }
        ],
      };
      await db.transaction((txn) =>
          SharedStoreDocuments.applySaleDocument(txn, remote, actor: 'Test'));
      final stored = (await db.query('sales_documents',
              where: 'id = ?', whereArgs: ['sale-remote-1']))
          .single;
      expect(stored['origin'], 'STORE');
      expect(stored['status'], 'VALIDATED');
      expect(
          (await CashRepository(db).receivableSales())
              .where((row) => row['id'] == 'sale-remote-1'),
          isEmpty);
    } finally {
      if (app.isOpen) await app.db.close();
      PathProviderPlatform.instance = original;
      final base = await Directory.systemTemp.resolveSymbolicLinks();
      final testDirectory = await directory.resolveSymbolicLinks();
      if (path.isWithin(base, testDirectory)) {
        await directory.delete(recursive: true);
      }
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}
