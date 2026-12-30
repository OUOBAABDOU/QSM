import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:qsm/core/network/mobile_store_invitation.dart';
import 'package:qsm/core/network/qsm_api_client.dart';
import 'package:qsm/data/app_database.dart';
import 'package:qsm/data/cash_repository.dart';
import 'package:qsm/data/contacts_repository.dart';
import 'package:qsm/data/mobile_store_access.dart';
import 'package:qsm/data/mobile_store_api.dart';
import 'package:qsm/data/mobile_store_ledger.dart';
import 'package:qsm/data/mobile_store_protocol.dart';
import 'package:qsm/data/product_repository.dart';
import 'package:qsm/data/purchase_repository.dart';
import 'package:qsm/data/security_repository.dart';
import 'package:qsm/data/stock_repository.dart';
import 'package:qsm/models/cash_payment_input.dart';
import 'package:qsm/models/purchase_line_input.dart';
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

  test('L’invitation transporte uniquement les données du magasin local', () {
    final print = List.filled(64, 'a').join();
    final original = MobileStoreInvitation(
      address: 'https://192.168.43.1:8647',
      fingerprint: print,
      storeId: const Uuid().v4(),
      login: 'Caissier essai',
      code: mobileSecret(),
    );
    final decoded = MobileStoreInvitation.parse(original.encode());
    expect(decoded.encode(), original.encode());
    expect(decoded.login, 'Caissier essai');
    expect(decoded.fingerprint, print);
    expect(
      () => MobileStoreInvitation.parse(
          original.encode().replaceFirst('192.168.43.1', 'example.org')),
      throwsA(isA<QsmApiException>()),
    );
  });

  test(
      'Le téléphone hôte consolide les réceptions, ventes et crédits sans doublon',
      () async {
    final original = PathProviderPlatform.instance;
    final directory = Directory.systemTemp.createTempSync('qsm-host-test-');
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
      // This scenario verifies synchronized credit workflows. Grant the
      // cashier this permission explicitly; it is no longer a default grant.
      await db.insert('qsm_role_permissions', {
        'role_id': 'CASHIER',
        'permission_code': 'sales.credit',
      });

      final products = ProductRepository(executor: db);
      await products.save(
        sku: 'CIM-TEST',
        name: 'Sac de ciment',
        unit: 'sac',
        purchasePrice: 0,
        salePrice: 5500,
        minStock: 0,
      );
      final product = (await products.list()).single;
      final barcode = await products.labelCode(product.id, owner);
      expect(await products.labelCode(product.id, owner), barcode);
      expect((await products.list(barcode: barcode)).single.id, product.id);
      const location = 'location_store_main';
      await StockRepository().receive(
          productId: product.id,
          locationId: location,
          quantity: 1,
          actor: owner);
      final host = await MobileStoreAccess.configure(owner,
          name: 'Magasin test',
          address: 'https://127.0.0.1:8647',
          fingerprint: List.filled(64, 'a').join());
      final store = host['store_id'];
      final api = MobileStoreApi(db);
      final invitation = await db.transaction((txn) async =>
          MobileStoreAccess.invite(
              txn, await MobileStoreAccess.owner(txn, owner), 'cashier'));
      final ownerAccess = mobileObject(await api.dispatch('POST', '/auth/login',
              address: '192.168.43.1',
              body: {'login': 'owner', 'password': password}))['access_token']
          as String;
      final cashierAccess = mobileObject(await api.dispatch(
              'POST', '/auth/login',
              address: '192.168.43.2',
              body: {'login': 'cashier', 'password': password}))['access_token']
          as String;
      final peer = const Uuid().v4();
      final association = {
        'device_id': peer,
        'name': 'Caisse Android',
        'code': invitation['code'],
        'expected_store_id': store,
      };
      final link = await api.dispatch('POST', '/devices/associate',
          token: cashierAccess, body: association);
      expect(
          await api.dispatch('POST', '/devices/associate',
              token: cashierAccess, body: association),
          link);
      await expectLater(
          api.dispatch('POST', '/devices/associate',
              token: cashierAccess,
              body: {...association, 'device_id': const Uuid().v4()}),
          throwsA(isA<MobileStoreError>()
              .having((error) => error.code, 'code', 'PAIRING_CODE')));
      final snapshot = mobileObject(await api.dispatch(
          'GET', '/devices/$peer/starting-stock',
          token: cashierAccess));
      expect(snapshot['position'], 0);
      expect((snapshot['products'] as List).single['codes'].single['code'],
          barcode);
      final access = mobileObject(await api.dispatch(
          'POST', '/devices/$peer/sync-access',
          token: cashierAccess, body: {'store_id': store}))['token'] as String;
      await api.dispatch('PUT', '/devices/$peer/offline-stock',
          token: access,
          body: {
            'store_id': store,
            'registers': [
              {
                'register_id': 'caisse',
                'name': 'Caisse Android',
                'location_id': location
              },
            ],
          });
      await api.dispatch('POST', '/offline-stock/grants',
          token: ownerAccess,
          key: 'grant-1',
          body: {
            'device_id': peer,
            'register_id': 'caisse',
            'product_id': product.id,
            'location_id': location,
            'quantity': '1'
          });
      final sale = {
        'store_id': store,
        'id': const Uuid().v4(),
        'reference': 'VTE-TEST',
        'kind': 'SALE',
        'total_minor': 550000,
        'stock': [
          {'product_id': product.id, 'location_id': location, 'quantity': '-1'}
        ],
        'offline_sale': {'device_id': peer, 'register_id': 'caisse'},
        'payments': [
          {'id': const Uuid().v4(), 'method': 'cash', 'amount_minor': 550000}
        ],
      };
      final recorded = await api.dispatch('POST', '/devices/$peer/operations',
          token: access, body: sale);
      expect(
          await api.dispatch('POST', '/devices/$peer/operations',
              token: access, body: sale),
          recorded);
      await expectLater(
          api.dispatch('POST', '/devices/$peer/operations',
              token: access,
              body: {...sale, 'id': const Uuid().v4(), 'payments': <Object>[]}),
          throwsA(isA<MobileStoreError>().having(
              (error) => error.code, 'code', 'OFFLINE_QUOTA_EXCEEDED')));
      expect(await MobileStoreLedger.stockAt(db, product.id, location), 0);
      expect(await MobileStoreLedger.position(db), 1);
      expect((await db.query('qsm_mobile_payments')).single['amount_minor'],
          550000);

      // The host can keep using its own receipt workflow. Its physical stock
      // can temporarily include its pending entry and a sale it has yet to pull.
      await StockRepository().receive(
          productId: product.id,
          locationId: location,
          quantity: 1,
          reference: 'BR-TEST',
          actor: owner);
      await db
          .transaction((txn) => MobileStoreLedger.verifyProjection(txn, host));
      expect((await db.query('qsm_outgoing_operations')).single['reference'],
          'BR-TEST');

      final purchases = PurchaseRepository(db);
      final supplier = await purchases.createSupplier(
          code: 'FOUR-TEST', name: 'Fournisseur');
      final order = await purchases.createPurchaseOrder(
        orderNumber: 'ACH-TEST',
        supplierId: supplier,
        lines: [
          PurchaseLineInput(productId: product.id, quantity: 4, unitCost: 1)
        ],
        actor: owner,
      );
      final orderLine =
          (await purchases.orderDetails(order)).single['id'] as String;
      await purchases.receivePurchase(
        purchaseOrderId: order,
        receiptNumber: 'BR-ACH-TEST',
        locationId: location,
        quantities: {orderLine: 2},
        actor: owner,
      );
      expect((await purchases.purchaseOrders()).single['status'],
          'PARTIALLY_RECEIVED');
      expect(
          (await purchases.orderDetails(order)).single['quantity_received'], 2);
      expect(
          await MobileStoreLedger.stockAt(db, product.id, location), 2000000);
      await api.dispatch('POST', '/offline-stock/grants',
          token: ownerAccess,
          key: 'grant-credit',
          body: {
            'device_id': peer,
            'register_id': 'caisse',
            'product_id': product.id,
            'location_id': location,
            'quantity': '2',
          });

      Future<Object?> send(MobileRow operation) =>
          api.dispatch('POST', '/devices/$peer/operations',
              token: access, body: {'store_id': store, ...operation});

      final customer = const Uuid().v4();
      await send({
        'id': customer,
        'kind': 'CUSTOMER',
        'reference': 'CLI-TEST',
        'stock': <Object>[],
        'payments': <Object>[],
        'customer': {
          'customer_code': 'CLI-TEST',
          'customer_type': 'INDIVIDUAL',
          'name': 'Client de la recette',
          'credit_limit_minor': 500000,
        },
      });
      final credit = const Uuid().v4();
      final creditSale = <String, Object?>{
        ...sale,
        'id': credit,
        'reference': 'VTE-CREDIT-TEST',
        'credit': {'customer_id': customer, 'due_on': '2027-01-30'},
        'payments': [
          {'id': const Uuid().v4(), 'method': 'cash', 'amount_minor': 100000},
        ],
      };
      final creditResult = await send(creditSale);
      expect(await send(creditSale), creditResult);
      await expectLater(
        send({
          ...creditSale,
          'id': const Uuid().v4(),
          'reference': 'VTE-CREDIT-EXCEDENT',
          'payments': <Object>[],
        }),
        throwsA(isA<MobileStoreError>()
            .having((error) => error.code, 'code', 'CREDIT_LIMIT')),
      );
      final installment = const Uuid().v4();
      final installmentOperation = <String, Object?>{
        'id': installment,
        'kind': 'CREDIT_PAYMENT',
        'reference': 'REG-TEST',
        'stock': <Object>[],
        'credit_id': credit,
        'payments': [
          {'id': installment, 'method': 'cash', 'amount_minor': 200000},
        ],
      };
      final accepted = await send(installmentOperation);
      expect(await send(installmentOperation), accepted);
      final surplus = const Uuid().v4();
      await expectLater(
        send({
          ...installmentOperation,
          'id': surplus,
          'payments': [
            {'id': surplus, 'method': 'cash', 'amount_minor': 250001},
          ],
        }),
        throwsA(isA<MobileStoreError>()
            .having((error) => error.code, 'code', 'CREDIT_PAYMENT_EXCESS')),
      );
      expect(await ContactsRepository.outstanding(db, 'CUSTOMER'), 250000);
      final customerSnapshot = mobileObject(await api
          .dispatch('GET', '/devices/$peer/customers', token: access, query: {
        'store_id': store as String,
        'through': '${await MobileStoreLedger.position(db)}',
      }));
      final records = mobileObject(customerSnapshot['data']);
      expect((records['credits'] as List).single['due_on'], '2027-01-30');
      expect((records['payments'] as List).single['amount_minor'], 200000);

      final keeperAccess = mobileObject(await api.dispatch(
              'POST', '/auth/login',
              address: '192.168.43.3',
              body: {'login': 'keeper', 'password': password}))['access_token']
          as String;
      final keeperInvitation = await db.transaction((txn) async =>
          MobileStoreAccess.invite(
              txn, await MobileStoreAccess.owner(txn, owner), 'keeper'));
      final keeperPeer = const Uuid().v4();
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

      final warehouse = 'location_warehouse_main';
      final transfer = <String, Object?>{
        'id': const Uuid().v4(),
        'kind': 'TRANSFER',
        'reference': 'TRF-TEST',
        'stock': [
          {'product_id': product.id, 'location_id': location, 'quantity': '-1'},
          {'product_id': product.id, 'location_id': warehouse, 'quantity': '1'},
        ],
        'payments': <Object>[],
      };
      await expectLater(
          api.dispatch('POST', '/devices/$peer/operations',
              token: access, body: {'store_id': store, ...transfer}),
          throwsA(isA<MobileStoreError>().having(
              (error) => error.code, 'code', 'STORE_OPERATION_DENIED')));
      await expectLater(
          api.dispatch('POST', '/devices/$keeperPeer/operations',
              token: keeperSync,
              body: {
                'store_id': store,
                ...transfer,
                'id': const Uuid().v4(),
                'stock': [
                  {
                    'product_id': product.id,
                    'location_id': location,
                    'quantity': '-1'
                  },
                  {
                    'product_id': product.id,
                    'location_id': warehouse,
                    'quantity': '2'
                  },
                ],
              }),
          throwsA(isA<MobileStoreError>()
              .having((error) => error.code, 'code', 'INVALID_REQUEST')));
      final transferred = await api.dispatch(
          'POST', '/devices/$keeperPeer/operations',
          token: keeperSync, body: {'store_id': store, ...transfer});
      expect(
          await api.dispatch('POST', '/devices/$keeperPeer/operations',
              token: keeperSync, body: {'store_id': store, ...transfer}),
          transferred);
      expect(await MobileStoreLedger.stockAt(db, product.id, location), 0);
      expect(
          await MobileStoreLedger.stockAt(db, product.id, warehouse), 1000000);

      final cash = CashRepository(db);
      final cashSession = await cash.openSession(
          cashRegisterId: 'cash_register_main', openingAmountMinor: 0);
      final balance = CashPaymentInput(
        saleId: credit,
        cashRegisterId: 'cash_register_main',
        sessionId: cashSession,
        paymentMethod: 'cash',
        amountMinor: 250000,
      );
      final receipt = await cash.recordPayment(balance,
          actor: owner, operationKey: 'credit-settlement-test');
      expect(
          await cash.recordPayment(balance,
              actor: owner, operationKey: 'credit-settlement-test'),
          receipt);
      expect(await cash.expectedCashBalance(cashSession), 250000);
      expect(await ContactsRepository.outstanding(db, 'CUSTOMER'), 0);
      expect(await cash.receivableSales(), isEmpty);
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

  test('La connexion par QR attend la validation du propriétaire', () async {
    final original = PathProviderPlatform.instance;
    final directory = Directory.systemTemp.createTempSync('qsm-join-test-');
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
      await MobileStoreAccess.configure(owner,
          name: 'Magasin test',
          address: 'https://127.0.0.1:8647',
          fingerprint: List.filled(64, 'a').join());
      final api = MobileStoreApi(db);
      final invitation = await db.transaction((txn) async =>
          MobileStoreAccess.invite(
              txn, await MobileStoreAccess.owner(txn, owner), 'cashier'));
      final pairBody = {
        'login': 'cashier',
        'code': invitation['code'],
        'device_id': 'device-join-1',
        'device': 'Caisse 2',
      };

      final pending = mobileObject(await api.dispatch('POST', '/auth/pair',
          address: '192.168.43.9', body: pairBody));
      expect(pending, {'pending': true});
      expect(
          mobileObject(await api.dispatch('POST', '/auth/pair',
              address: '192.168.43.9', body: pairBody)),
          {'pending': true});

      final requests = await MobileStoreAccess.joinRequests(owner);
      expect(requests, hasLength(1));
      expect(requests.single['device_name'], 'Caisse 2');
      expect(requests.single['username'], 'cashier');

      await MobileStoreAccess.approveJoin(
          owner, requests.single['id'] as String);
      expect(await MobileStoreAccess.joinRequests(owner), isEmpty);
      final approved = mobileObject(await api.dispatch('POST', '/auth/pair',
          address: '192.168.43.9', body: pairBody));
      expect(approved['access_token'], isA<String>());
      expect(approved['expires_at'], isA<String>());

      final deniedInvite = await db.transaction((txn) async =>
          MobileStoreAccess.invite(
              txn, await MobileStoreAccess.owner(txn, owner), 'cashier'));
      final deniedBody = {
        'login': 'cashier',
        'code': deniedInvite['code'],
        'device_id': 'device-join-2',
        'device': 'Caisse 3',
      };
      await api.dispatch('POST', '/auth/pair',
          address: '192.168.43.10', body: deniedBody);
      final deniedRequests = await MobileStoreAccess.joinRequests(owner);
      expect(deniedRequests, hasLength(1));
      await MobileStoreAccess.denyJoin(
          owner, deniedRequests.single['id'] as String);
      await expectLater(
          api.dispatch('POST', '/auth/pair',
              address: '192.168.43.10', body: deniedBody),
          throwsA(isA<MobileStoreError>().having(
              (error) => error.code, 'code', 'PAIRING_CODE_NOT_FOUND')));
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
