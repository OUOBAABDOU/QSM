import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import 'mobile_store_protocol.dart';
import 'money.dart';
import 'operation_transaction.dart';
import 'security_repository.dart';
import 'shared_credit_ledger.dart';
import 'shared_credit_migration.dart';
import 'shared_customers.dart';
import 'shared_purchase_operations.dart';
import 'shared_store_documents.dart';

typedef _StockKey = (String, String);

class MobileStoreLedger {
  static const _periodStock = '''
    WITH movements AS (
      SELECT product_id, to_location_id AS location, quantity AS delta
      FROM stock_movements WHERE to_location_id IS NOT NULL
      UNION ALL
      SELECT product_id, from_location_id, -quantity
      FROM stock_movements WHERE from_location_id IS NOT NULL
    )
    SELECT p.server_id AS product_id, l.server_id AS location_id,
      p.active AS product_active, l.active AS location_active, SUM(m.delta) AS quantity
    FROM movements m JOIN products p ON p.id = m.product_id
    JOIN stock_locations l ON l.id = m.location
    GROUP BY p.id, l.id
  ''';

  static Future<void> mapCatalogue(DatabaseExecutor db) async {
    await db
        .execute('UPDATE products SET server_id = id WHERE server_id IS NULL');
    await db.execute(
        'UPDATE stock_locations SET server_id = id WHERE server_id IS NULL');
  }

  static Future<List<MobileRow>> physical(DatabaseExecutor db) =>
      db.rawQuery(_periodStock);

  static Future<void> open(Transaction txn) async {
    await mapCatalogue(txn);
    final reserved = await txn.query('sale_reserved_stock',
        columns: ['product_id'], limit: 1);
    if (reserved.isNotEmpty) {
      throw StateError(
          'Termine ou libère les réservations de vente avant de créer le magasin du téléphone.');
    }
    final traced = await txn.rawQuery('''
      WITH traced AS (
        SELECT product_id, lot_id, serial_id, to_location_id AS location, quantity AS quantity
        FROM stock_movements WHERE to_location_id IS NOT NULL AND (lot_id IS NOT NULL OR serial_id IS NOT NULL)
        UNION ALL
        SELECT product_id, lot_id, serial_id, from_location_id, -quantity
        FROM stock_movements WHERE from_location_id IS NOT NULL AND (lot_id IS NOT NULL OR serial_id IS NOT NULL)
      )
      SELECT 1 FROM traced GROUP BY product_id, location, lot_id, serial_id
      HAVING ABS(SUM(quantity)) > 0.0000005 LIMIT 1
    ''');
    if (traced.isNotEmpty) {
      throw StateError(
          'Prépare une base de partage avec le stock par article et emplacement. Des quantités suivies par lot ou numéro de série figurent dans cette base.');
    }
    final duplicates = await txn.rawQuery('''
      WITH codes AS (
        SELECT id AS product_id, sku AS code FROM products WHERE active = 1
        UNION ALL SELECT id, barcode FROM products WHERE active = 1 AND barcode IS NOT NULL
        UNION ALL SELECT c.product_id, c.code FROM qsm_shared_product_codes c
          JOIN products p ON p.id = c.product_id AND p.active = 1
      )
      SELECT code FROM codes WHERE TRIM(code) != '' GROUP BY code COLLATE NOCASE
      HAVING COUNT(DISTINCT product_id) > 1 LIMIT 1
    ''');
    if (duplicates.isNotEmpty) {
      final code = duplicates.single['code'];
      throw StateError(
          'Le code $code désigne plusieurs articles. Corrige le catalogue avant de le partager.');
    }
    for (final row in await physical(txn)) {
      final quantity = (row['quantity'] as num).toDouble();
      if (!quantity.isFinite ||
          quantity.abs() >= 1e12 ||
          quantity < -0.0000005) {
        throw StateError(
            'Le stock de départ comporte une quantité hors limites.');
      }
      final value = mobileMicros(quantity.toStringAsFixed(6));
      if (value == 0) continue;
      if (row['product_active'] != 1 ||
          row['location_active'] != 1 ||
          (quantity - value / 1000000).abs() > 0.00000001) {
        throw StateError(
            'Vérifie les articles archivés et les quantités du stock de départ.');
      }
      await txn.insert('qsm_mobile_balances', {
        'product_id': row['product_id'],
        'location_id': row['location_id'],
        'micros': value,
      });
    }
  }

  static Future<MobileRow> catalogue(Transaction txn) async {
    await mapCatalogue(txn);
    final locations = await txn.rawQuery('''
      SELECT server_id AS id, code, name, location_type FROM stock_locations
      WHERE active = 1 ORDER BY code
    ''');
    final products =
        await txn.query('products', where: 'active = 1', orderBy: 'sku');
    final codes = <String, List<MobileRow>>{};
    for (final row
        in await txn.query('qsm_shared_product_codes', orderBy: 'code')) {
      (codes[row['product_id'] as String] ??= []).add({
        'code': row['code'],
        'unit': row['unit'],
        'stock_factor': row['stock_factor'],
      });
    }
    return {
      'locations': locations,
      'products': [
        for (final row in products)
          {
            'id': row['server_id'],
            'sku': row['sku'],
            'name': row['name'],
            'stock_unit': row['unit'],
            'retail_minor': amountInMinorUnits(row['sale_price'] as num),
            'codes': [
              if (row['barcode'] case final String code when code.isNotEmpty)
                {'code': code, 'unit': row['unit'], 'stock_factor': 1},
              for (final code in codes[row['id']] ?? const <MobileRow>[])
                if (code['code'] != row['barcode']) code,
            ],
          },
      ],
    };
  }

  static Future<int> position(DatabaseExecutor db) async => (await db.rawQuery(
          'SELECT COALESCE(MAX(position), 0) AS p FROM qsm_mobile_events'))
      .single['p'] as int;

  // The host also uses the ordinary QSM stock screens. Account for its
  // unsent entries and for remote events not yet applied to those screens.
  static Future<void> verifyProjection(Transaction txn, MobileRow host) async {
    final start = (await txn.query('qsm_starting_stock',
            where: 'store_id = ?', whereArgs: [host['store_id']]))
        .singleOrNull;
    final cursor = start?['feed_position'] as int?;
    const mismatch = MobileStoreError(409, 'STORE_CURSOR_CHANGED',
        'Le journal et le stock du téléphone hôte diffèrent. Vérifie les opérations à rapprocher avant de poursuivre.');
    if (cursor == null || cursor > await position(txn)) throw mismatch;
    await mapCatalogue(txn);
    final expected = <_StockKey, int>{
      for (final row in await txn.query('qsm_mobile_balances'))
        (row['product_id'] as String, row['location_id'] as String):
            row['micros'] as int,
    };
    void adjust(MobileRow payload, int sign) {
      for (final line in mobileRows(payload['stock'], 500)) {
        final product = line['product_id'];
        final location = line['location_id'];
        if (product is! String || location is! String) throw mismatch;
        final key = (product, location);
        expected[key] =
            (expected[key] ?? 0) + sign * mobileMicros(line['quantity']);
      }
    }

    for (final row in await txn.rawQuery('''
      SELECT o.payload FROM qsm_outgoing_operations o WHERE o.store_id = ?
      AND NOT EXISTS (SELECT 1 FROM qsm_mobile_events e WHERE e.id = o.id)
    ''', [host['store_id']])) {
      final operation = mobileObject(jsonDecode(row['payload'] as String));
      if (operation['credit'] == null) adjust(operation, 1);
    }
    for (final row in await txn.query('qsm_mobile_events',
        columns: ['operation'],
        where: 'position > ? AND device_id != ?',
        whereArgs: [cursor, host['device_id']])) {
      final operation = mobileObject(jsonDecode(row['operation'] as String));
      // Linked receipts already update the host's business stock at acceptance.
      if (operation['kind'] != purchaseReceiptOperation) adjust(operation, -1);
    }
    for (final row in await physical(txn)) {
      final key = (row['product_id'] as String, row['location_id'] as String);
      final local = (row['quantity'] as num).toDouble();
      if (!local.isFinite ||
          local.abs() >= 1e12 ||
          ((expected.remove(key) ?? 0) / 1000000 - local).abs() > 0.0000005) {
        throw mismatch;
      }
    }
    if (expected.values.any((quantity) => quantity != 0)) throw mismatch;
  }

  static Future<MobileRow> snapshot(Transaction txn, MobileRow device) async =>
      {
        'device': device,
        'captured_at': utcNow(),
        'position': await position(txn),
        ...await catalogue(txn),
        'balances': [
          for (final row
              in await txn.query('qsm_mobile_balances', where: 'micros > 0'))
            {
              'product_id': row['product_id'],
              'location_id': row['location_id'],
              'on_hand_qty': mobileQuantity(row['micros'] as int),
            },
        ],
      };

  static Future<MobileRow> changes(
      Transaction txn, MobileActor actor, int after, int limit) async {
    if (after < 0 || limit < 1 || limit > 200) throw invalidMobileRequest;
    if (after > await position(txn)) {
      throw const MobileStoreError(409, 'STORE_CURSOR_CHANGED',
          'Le journal du téléphone hôte a reculé. Le responsable doit vérifier la sauvegarde.');
    }
    final events = await txn.query('qsm_mobile_events',
        where: 'position > ?',
        whereArgs: [after],
        orderBy: 'position',
        limit: limit + 1);
    return {
      'changes': [
        for (final event in events.take(limit)) _view(event, actor.role)
      ],
      'has_more': events.length > limit,
    };
  }

  static MobileRow _view(MobileRow row, String role) {
    final operation = mobileObject(jsonDecode(row['operation'] as String));
    if (operation['kind'] == purchaseReceiptOperation) {
      operation['kind'] = 'RECEIPT';
      operation['purchase_receipt'] = true;
    }
    if (operation['kind'] == purchaseOrderOperation && role == 'CASHIER') {
      operation['reference'] = 'Commande fournisseur';
    }
    if (operation['kind'] == creditPaymentOperation) {
      operation['kind'] = 'PAYMENT';
      operation['credit_payment'] = true;
    }
    if (operation['kind'] == customerOperation && role == 'STOCK_KEEPER') {
      operation['reference'] = 'Fiche client';
    }
    if (role == 'STOCK_KEEPER') {
      operation['payments'] = <Object>[];
      operation.remove('total_minor');
      operation.remove('sale_id');
      operation.remove('document');
      operation.remove('delivery');
      if (operation['kind'] == 'PAYMENT') {
        operation['reference'] = 'Encaissement';
      }
      operation.remove('consignment_return');
      operation.remove('consignment_credit_application');
    }
    return {
      'position': row['position'],
      'accepted_at': row['accepted_at'],
      'actor': row['actor'],
      'operation': operation,
    };
  }

  static Future<MobileRow> accept(Transaction txn, String deviceId,
      MobileActor actor, MobileRow raw) async {
    final id = mobileText(raw, 'id', 64);
    final kind = mobileText(raw, 'kind', 16);
    final purchase = isPurchaseOperation(kind);
    final customer = kind == customerOperation;
    final creditPayment = kind == creditPaymentOperation;
    final creditSale = kind == 'SALE' && raw['credit'] != null;
    final needed = {'RECEIPT', 'TRANSFER', 'ADJUSTMENT'}.contains(kind)
        ? 'STOCK_KEEPER'
        : 'CASHIER';
    if (!purchase &&
        !customer &&
        !creditPayment &&
        !{'RECEIPT', 'SALE', 'PAYMENT', 'TRANSFER', 'ADJUSTMENT', 'DELIVERY', 'CONSIGNMENT'}
            .contains(kind)) {
      throw invalidMobileRequest;
    }
    if (purchase
        ? !{'OWNER', 'MANAGER', 'STOCK_KEEPER'}.contains(actor.role)
        : actor.role != 'OWNER' &&
            actor.role != needed &&
            !(actor.role == 'MANAGER' &&
                (customer || creditPayment || creditSale || kind == 'CONSIGNMENT'))) {
      throw const MobileStoreError(403, 'STORE_OPERATION_DENIED',
          'Le compte associé ne peut pas partager cette opération.');
    }
    final reference = mobileText(raw, 'reference', 240);
    final fingerprint = sha256Text(mobileCanonicalJson(raw));
    final previous =
        (await txn.query('qsm_mobile_events', where: 'id = ?', whereArgs: [id]))
            .singleOrNull;
    if (previous != null) {
      if (previous['device_id'] == deviceId &&
          previous['fingerprint'] == fingerprint) {
        return _view(previous, actor.role);
      }
      throw const MobileStoreError(409, 'REPLAY_CONFLICT',
          'Cet identifiant correspond à une autre opération du magasin.');
    }
    var stock = mobileRows(raw['stock'], 500);
    final payments = mobileRows(raw['payments'], 50);
    final total = raw['total_minor'];
    final saleId =
        raw['sale_id'] == null ? null : mobileText(raw, 'sale_id', 64);
    if ((purchase || customer) &&
            (stock.isNotEmpty ||
                payments.isNotEmpty ||
                total != null ||
                saleId != null) ||
        !purchase && raw['purchase'] != null ||
        !customer && raw['customer'] != null ||
        !creditSale && raw['credit'] != null ||
        !creditPayment && raw['credit_id'] != null ||
        kind == 'RECEIPT' &&
            (stock.isEmpty ||
                payments.isNotEmpty ||
                total != null ||
                saleId != null) ||
        kind == 'TRANSFER' &&
            (stock.isEmpty ||
                payments.isNotEmpty ||
                total != null ||
                saleId != null) ||
        kind == 'ADJUSTMENT' &&
            (stock.isEmpty ||
                payments.isNotEmpty ||
                total != null ||
                saleId != null) ||
        kind == 'DELIVERY' &&
            (stock.isNotEmpty ||
                payments.isNotEmpty ||
                total != null ||
                saleId != null ||
                raw['delivery'] == null) ||
        kind == 'CONSIGNMENT' &&
            (stock.isNotEmpty || payments.isNotEmpty || total != null ||
                raw['consignment_return'] == null) ||
        kind != 'SALE' && raw['document'] != null ||
        kind != 'DELIVERY' && raw['delivery'] != null ||
        kind != 'CONSIGNMENT' && raw['consignment_return'] != null ||
        kind != 'SALE' && raw['consignment_credit_application'] != null ||
        kind == 'SALE' &&
            (stock.isEmpty ||
                total is! int ||
                total < 0 ||
                total > maxMobileMinor ||
                saleId != null) ||
        (kind == 'PAYMENT' || creditPayment) &&
            (stock.isNotEmpty || payments.length != 1 || total != null) ||
        creditPayment && saleId != null ||
        kind != 'SALE' && raw['offline_sale'] != null) {
      throw invalidMobileRequest;
    }

    MobileRow? consignmentApplication;
    if (raw['consignment_credit_application'] != null) {
      consignmentApplication = mobileObject(raw['consignment_credit_application']);
      final amount = consignmentApplication['amount_minor'];
      final document = mobileObject(raw['document']);
      if (amount is! int || amount <= 0 || amount > maxMobileMinor ||
          mobileText(consignmentApplication, 'id', 64).isEmpty ||
          document['customer_id'] != mobileText(consignmentApplication, 'customer_id', 100)) {
        throw invalidMobileRequest;
      }
    }

    if (kind == 'CONSIGNMENT') {
      final returned = mobileObject(raw['consignment_return']);
      final quantity = returned['quantity'];
      final amount = returned['amount_minor'];
      final settlement = mobileText(returned, 'settlement', 16);
      final creditMinor = returned['credit_minor'] ?? 0;
      final writeoffMinor = returned['writeoff_minor'] ?? 0;
      if (mobileText(returned, 'consignment_line_id', 64).isEmpty ||
          mobileText(returned, 'sale_id', 64).isEmpty ||
          saleId != mobileText(returned, 'sale_id', 64) ||
          quantity is! num || !quantity.isFinite || quantity <= 0 ||
          amount is! int || amount <= 0 || amount > maxMobileMinor ||
          !{'cash', 'account'}.contains(settlement) ||
          settlement == 'cash' && !paymentMethods.containsKey(mobileText(returned, 'payment_method', 32)) ||
          settlement == 'account' &&
              (creditMinor is! int || writeoffMinor is! int ||
                  creditMinor < 0 || writeoffMinor < 0 ||
                  creditMinor + writeoffMinor != amount ||
                  creditMinor > 0 && returned['credit_entry_id'] is! String ||
                  writeoffMinor > 0 && returned['writeoff_entry_id'] is! String) ||
          mobileText(returned, 'reason', 500).isEmpty) {
        throw invalidMobileRequest;
      }
    }

    var paid = 0;
    final paymentIds = <String>{};
    for (final payment in payments) {
      final paymentId = mobileText(payment, 'id', 64);
      final amount = payment['amount_minor'];
      if (!paymentIds.add(paymentId) ||
          amount is! int ||
          amount <= 0 ||
          amount > maxMobileMinor ||
          !paymentMethods.containsKey(payment['method'])) {
        throw invalidMobileRequest;
      }
      if ((await txn.query('qsm_mobile_payments',
              columns: ['id'],
              where: 'id = ?',
              whereArgs: [paymentId],
              limit: 1))
          .isNotEmpty) {
        throw const MobileStoreError(409, 'PAYMENT_ALREADY_SHARED',
            'Cet encaissement figure déjà dans le journal.');
      }
      paid += amount;
    }
    final saleTotal =
        saleId == null ? total : await _remainingPayment(txn, saleId);
    if (saleTotal is int && paid > saleTotal) {
      throw const MobileStoreError(409, 'STORE_PAYMENT_EXCESS',
          'Les règlements dépassent le total de cette vente.');
    }
    if (kind == 'SALE' && consignmentApplication != null &&
        (consignmentApplication['amount_minor'] as int) > (total as int) - paid) {
      throw invalidMobileRequest;
    }
    if (kind == 'PAYMENT' &&
        saleId != null &&
        await hasSharedCredit(txn) &&
        await SharedCreditLedger.credit(txn, saleId) != null) {
      final legacy = await txn.query('cash_transactions',
          columns: ['id'],
          where: "id = ? AND sale_id = ? AND transaction_type = 'payment'",
          whereArgs: [payments.single['id'], saleId]);
      if (legacy.isEmpty) {
        throw const MobileStoreError(409, 'CREDIT_PAYMENT_REQUIRED',
            'Sélectionne le crédit partagé dans Caisse pour le régler.');
      }
    }
    MobileRow? credit, creditReceipt;
    if (creditSale) {
      final consignmentApplied = consignmentApplication?['amount_minor'] as int? ?? 0;
      credit = await SharedCreditLedger.prepareSale(txn, id, reference,
          mobileObject(raw['credit']), (total as int) - paid - consignmentApplied, actor);
    }
    if (creditPayment) {
      final payment = payments.single;
      if (payment['id'] != id) throw invalidMobileRequest;
      creditReceipt = await SharedCreditLedger.preparePayment(
          txn, id, mobileText(raw, 'credit_id', 64), payment, reference);
    }
    if (customer) {
      await SharedCustomers.accept(
          txn, id, mobileObject(raw['customer']), reference);
    }

    String? register;
    if (kind == 'SALE') {
      final evidence = mobileObject(raw['offline_sale']);
      if (evidence['device_id'] != deviceId) {
        throw const MobileStoreError(409, 'OFFLINE_DEVICE_CHANGED',
            'La vente a utilisé la quantité réservée à un autre appareil.');
      }
      register = mobileText(evidence, 'register_id', 64);
    }
    await mapCatalogue(txn);
    String? orderId;
    if (purchase) {
      final accepted = await SharedPurchaseOperations.apply(
          txn, id, kind, reference, mobileObject(raw['purchase']), actor);
      orderId = accepted.orderId;
      stock = accepted.stock;
    }
    final movements = <_StockKey, int>{};
    for (final line in stock) {
      final product = mobileText(line, 'product_id', 100);
      final location = mobileText(line, 'location_id', 100);
      final delta = mobileMicros(line['quantity']);
      if (kind == 'SALE'
          ? delta >= 0
          : kind == 'TRANSFER'
              ? delta == 0
              : kind == 'ADJUSTMENT'
                  ? delta == 0
                  : delta <= 0) {
        throw invalidMobileRequest;
      }
      final key = (product, location);
      final combined = (movements[key] ?? 0) + delta;
      if (combined.abs() > maxMobileMicros) throw invalidMobileRequest;
      movements[key] = combined;
    }
    if (kind == 'TRANSFER') {
      final net = <String, int>{};
      for (final entry in movements.entries) {
        net[entry.key.$1] = (net[entry.key.$1] ?? 0) + entry.value;
      }
      if (net.values.any((quantity) => quantity != 0)) {
        throw invalidMobileRequest;
      }
    }
    for (final entry in movements.entries) {
      final (product, location) = entry.key;
      await _stockItem(txn, 'products', product, 'PRODUCT_NOT_FOUND');
      await _stockItem(txn, 'stock_locations', location, 'LOCATION_NOT_FOUND');
      final delta = entry.value;
      if (register != null) {
        final updated = await txn.rawUpdate('''
          UPDATE qsm_mobile_quotas SET used = used + ?
          WHERE device_id = ? AND register_id = ? AND product_id = ? AND location_id = ?
            AND granted - used >= ?
        ''', [-delta, deviceId, register, product, location, -delta]);
        if (updated != 1) {
          throw const MobileStoreError(409, 'OFFLINE_QUOTA_EXCEEDED',
              'La caisse a dépassé la quantité attribuée.');
        }
      }
      final remaining = await stockAt(txn, product, location) + delta;
      if (remaining < 0 || remaining > maxMobileMicros) {
        throw const MobileStoreError(409, 'INSUFFICIENT_STOCK',
            'Le solde du magasin ne permet pas ce mouvement de stock.');
      }
      await txn.insert('qsm_mobile_balances',
          {'product_id': product, 'location_id': location, 'micros': remaining},
          conflictAlgorithm: ConflictAlgorithm.replace);
    }
    if (kind == 'SALE' && raw['document'] != null) {
      try {
        await SharedStoreDocuments.applySaleDocument(txn, raw['document'],
            actor: actor.name);
      } on StateError {
        throw invalidMobileRequest;
      }
    }
    if (consignmentApplication != null) {
      final customerId = mobileText(consignmentApplication, 'customer_id', 100);
      final customerRows = await txn.query('customers', columns: ['id'],
          where: 'id = ? OR store_customer_id = ?',
          whereArgs: [customerId, customerId], limit: 1);
      if (customerRows.isEmpty) throw invalidMobileRequest;
      final available = (await txn.rawQuery('''
        SELECT COALESCE(SUM(signed_minor),0) AS balance
        FROM qsm_store_customer_entries WHERE customer_id = ?
          AND (description LIKE 'Consigne rendue%' OR description LIKE 'Crédit consigne utilisé%')
      ''', [customerRows.single['id']])).single['balance'] as int;
      if ((consignmentApplication['amount_minor'] as int) > -available) {
        throw const MobileStoreError(409, 'CONSIGNMENT_CREDIT_EXCESS',
            'Le crédit de consigne disponible a changé. Rouvre l’encaissement.');
      }
      await txn.insert('qsm_store_customer_entries', {
        'id': consignmentApplication['id'],
        'customer_id': customerRows.single['id'],
        'description': 'Crédit consigne utilisé',
        'signed_minor': consignmentApplication['amount_minor'],
        'recorded_at': utcNow(),
        'sale_id': id,
      });
      final paymentEntryId = mobileText(consignmentApplication, 'payment_entry_id', 64);
      if (paymentEntryId.isNotEmpty) {
        await txn.insert('qsm_store_customer_entries', {
          'id': paymentEntryId,
          'customer_id': customerRows.single['id'],
          'description': 'Paiement par crédit consigne',
          'signed_minor': -(consignmentApplication['amount_minor'] as int),
          'recorded_at': utcNow(),
          'sale_id': id,
        });
      }
    }
    if (kind == 'DELIVERY') {
      try {
        await SharedStoreDocuments.applyDelivery(txn, raw['delivery'],
            actor: actor.name);
      } on StateError {
        throw invalidMobileRequest;
      }
    }
    final acceptedAt = utcNow();
    if (kind == 'CONSIGNMENT') {
      final host = (await txn.query('qsm_mobile_host', columns: ['store_id'],
          where: 'singleton = 1', limit: 1)).singleOrNull;
      if (host == null) throw invalidMobileRequest;
      await SharedStoreDocuments.applyConsignmentReturn(
        txn, raw['consignment_return'], operationId: id,
        storeId: host['store_id'] as String, actor: actor.name,
        acceptedAt: acceptedAt,
      );
    }
    final operation = {
      'id': id,
      'kind': kind,
      'reference': reference,
      'stock': stock,
      'payments': payments,
      if (total != null) 'total_minor': total,
      if (creditSale) 'credit_sale': true,
      if (creditReceipt != null)
        'sale_id': creditReceipt['credit_id']
      else if (saleId != null)
        'sale_id': saleId,
      if (raw['document'] != null) 'document': raw['document'],
      if (raw['delivery'] != null) 'delivery': raw['delivery'],
      if (kind == 'CONSIGNMENT') 'consignment_return': raw['consignment_return'],
      if (consignmentApplication != null)
        'consignment_credit_application': consignmentApplication,
    };
    final event = <String, Object?>{
      'id': id,
      'device_id': deviceId,
      'fingerprint': fingerprint,
      'accepted_at':
          credit?['issued_at'] ?? creditReceipt?['recorded_at'] ?? acceptedAt,
      'actor': actor.name,
      'operation': jsonEncode(operation),
    };
    final accepted = await txn.insert('qsm_mobile_events', event);
    if (orderId != null) {
      await txn.update('purchase_orders', {'store_position': accepted},
          where: 'id = ?', whereArgs: [orderId]);
    }
    if (credit != null) await txn.insert('qsm_store_credits', credit);
    if (creditReceipt != null) {
      await txn.insert('qsm_store_credit_payments', creditReceipt);
    }
    for (final payment in payments) {
      await txn.insert('qsm_mobile_payments', {
        'id': payment['id'],
        'sale_id': kind == 'SALE' ? id : saleId,
        'amount_minor': payment['amount_minor'],
      });
    }
    await appendAudit(txn,
        action: 'MOBILE_OPERATION_ACCEPTED',
        entity: 'store_operation',
        id: id,
        actorId: actor.id,
        deviceId: deviceId,
        details: {'kind': kind, 'position': accepted});
    return _view({...event, 'position': accepted}, actor.role);
  }

  static Future<int> _remainingPayment(Transaction txn, String saleId) async {
    final original = (await txn.query('qsm_mobile_events',
            columns: ['operation'], where: 'id = ?', whereArgs: [saleId]))
        .singleOrNull;
    final sale = original == null
        ? null
        : mobileObject(jsonDecode(original['operation'] as String));
    if (sale == null || sale['kind'] != 'SALE' || sale['total_minor'] is! int) {
      throw const MobileStoreError(409, 'STORE_SALE_MISSING',
          'La vente doit être envoyée avant son règlement.');
    }
    final paid = (await txn.rawQuery(
            'SELECT COALESCE(SUM(amount_minor), 0) AS paid FROM qsm_mobile_payments WHERE sale_id = ?',
            [saleId]))
        .single['paid'] as int;
    final application = sale['consignment_credit_application'];
    final appliedCredit = application is Map &&
            application['amount_minor'] is int
        ? application['amount_minor'] as int
        : 0;
    return (sale['total_minor'] as int) - paid - appliedCredit;
  }

  static Future<void> _stockItem(
      Transaction txn, String table, String id, String code) async {
    if ((await txn.query(table,
            columns: ['id'],
            where: 'server_id = ? AND active = 1',
            whereArgs: [id],
            limit: 1))
        .isEmpty) {
      throw MobileStoreError(409, code,
          'L’article ou l’emplacement doit être rapproché du catalogue de l’hôte.');
    }
  }

  static Future<int> stockAt(
          DatabaseExecutor db, String product, String location) async =>
      (await db.query('qsm_mobile_balances',
              columns: ['micros'],
              where: 'product_id = ? AND location_id = ?',
              whereArgs: [product, location]))
          .singleOrNull?['micros'] as int? ??
      0;

  static Future<int> freeAt(
      DatabaseExecutor db, String product, String location) async {
    final reserved = (await db.rawQuery('''
      SELECT COALESCE(SUM(granted - used), 0) AS reserved FROM qsm_mobile_quotas
      WHERE product_id = ? AND location_id = ?
    ''', [product, location])).single['reserved'] as int;
    return await stockAt(db, product, location) - reserved;
  }
}
