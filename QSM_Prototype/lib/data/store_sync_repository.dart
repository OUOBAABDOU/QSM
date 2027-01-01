import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import '../core/network/qsm_api_client.dart';
import 'money.dart';
import 'operation_transaction.dart';
import 'security_repository.dart';
import 'shared_credit_ledger.dart';
import 'shared_credit_submissions.dart';
import 'shared_customers.dart';
import 'shared_purchase_operations.dart';
import 'shared_purchase_snapshot.dart';
import 'shared_store_documents.dart';
import 'stock_ledger.dart';
import 'store_conflict_journal.dart';
import 'store_device_repository.dart';
import 'store_offline_stock.dart';
import 'store_starting_stock.dart';
import 'store_sync_access.dart';

typedef _Row = Map<String, Object?>;
typedef StoreSyncStatus = ({
  StoreDeviceLink? link,
  bool ready,
  bool automatic,
  int pending,
  int review,
  DateTime? lastSync,
  List<String> issues,
  List<Map<String, Object?>> payments,
  List<Map<String, Object?>> quotas,
});

class StoreSyncRepository {
  StoreSyncRepository(this.session, {required this.forCash});

  final QsmSession session;
  final bool forCash;
  String get permission => forCash ? 'cash.manage' : 'stock.read';
  Database get _db => session.repository.db;
  String get _path => '/devices/${session.deviceId}';

  static final _syncing = <Database>{};
  static final updates = ValueNotifier<int>(0);
  static const _retryable = {
    'INSUFFICIENT_STOCK',
    'STOCK_RESERVED_OFFLINE',
    'OFFLINE_QUOTA_EXCEEDED',
    'LOCATION_NOT_FOUND',
    'PRODUCT_NOT_FOUND',
    'STORE_SALE_MISSING',
    'STORE_PAYMENT_EXCESS',
  };
  static const _rejected = {
    ..._retryable,
    'INVALID_REQUEST',
    'INVALID_STORE_OPERATION',
    'QUANTITY_OUT_OF_RANGE',
    'PAYMENT_ALREADY_SHARED',
    'PURCHASE_CONFLICT',
    'CUSTOMER_CONFLICT',
    'CREDIT_LIMIT',
    'CREDIT_REFERENCE_USED',
    'CREDIT_PAYMENT_EXCESS',
    'CREDIT_PAYMENT_REQUIRED',
    'OFFLINE_DEVICE_CHANGED',
    'REPLAY_CONFLICT',
    'STORE_OPERATION_ID_USED',
    'STORE_OPERATION_DENIED',
  };

  Future<StoreSyncStatus?> status() => _db.transaction((txn) async {
        await session.check(permission, executor: txn);
        final link = await _link(txn);
        final source = await _source(txn);
        if (link == null && source == null) return null;
        final storeId = source?['store_id'] as String?;
        final ready = link != null &&
            link.storeId == storeId &&
            source?['feed_position'] != null;
        const unresolved = '''
          NOT EXISTS (
            SELECT 1 FROM qsm_store_conflicts c WHERE c.store_id = o.store_id
            AND c.device_id = ? AND c.operation_id = o.id
            AND c.direction = 'OUTGOING' AND c.decision = 'RESOLVED'
          )
        ''';
        final counts = {
          for (final row in await txn.rawQuery('''
        SELECT state, COUNT(*) AS count FROM qsm_outgoing_operations o
        WHERE store_id = ? AND state != 'SYNCED' AND $unresolved GROUP BY state
      ''', [storeId, link?.deviceId])) row['state']: row['count'] as int,
        };
        final reviews = await txn.rawQuery('''
          SELECT reference, kind, review_reason FROM qsm_outgoing_operations o
          WHERE store_id = ? AND state = 'REVIEW' AND $unresolved ORDER BY o.rowid DESC LIMIT 3
        ''', [storeId, link?.deviceId]);
        final feedError = source?['feed_error'] as String?;
        final quotas = forCash && link != null
            ? await StoreOfflineStock.available(txn, link.deviceId)
            : const <_Row>[];
        final issues = [
          if (link == null)
            'Associe cet appareil dans Administration → Appareils du magasin.'
          else if (!ready)
            'Vérifie le stock de départ dans Administration → Appareils du magasin.',
          if (feedError != null) feedError,
          if (quotas.any((quota) => quota['valid'] != 1))
            'Une attribution de stock ne correspond plus au journal. Demande au responsable de la vérifier.',
          for (final row in reviews)
            if (!forCash && row['kind'] == 'PAYMENT')
              'Un règlement doit être vérifié dans Caisse.'
            else
              "${row['reference']} · ${row['review_reason']}",
        ];
        final payments = forCash
            ? await txn.query('qsm_shared_payments',
                where: 'store_id = ?',
                whereArgs: [storeId],
                orderBy: 'position DESC, rowid DESC',
                limit: 30)
            : const <_Row>[];
        return (
          link: link,
          ready: ready,
          automatic: ready && await StoreSyncAccess.read(link) != null,
          pending: counts['PENDING'] ?? 0,
          review: counts['REVIEW'] ?? 0,
          lastSync: DateTime.tryParse(source?['last_sync_at'] as String? ?? ''),
          issues: issues,
          payments: payments,
          quotas: quotas,
        );
      });

  Future<void> synchronize({String? password, bool automatic = false}) async {
    await session.check(permission);
    if (!_syncing.add(_db)) {
      if (automatic || password == null) return;
      throw StateError('Une synchronisation est déjà en cours.');
    }
    var attempted = false;
    try {
      final link = await _link(_db);
      final source = await _source(_db);
      final start = source?['feed_position'] as int?;
      if (link == null ||
          source?['store_id'] != link.storeId ||
          start == null) {
        if (automatic) return;
        throw StateError(
            'Vérifie l’association de l’appareil et le stock de départ.');
      }
      if (password != null) {
        attempted = true;
        final access =
            (address: link.address, login: link.login, password: password);
        await withStoreAuthentication(access, (api, token) async {
          final result = storeObject(await api.send(
            'POST',
            '$_path/sync-access',
            token: token,
            body: {'store_id': link.storeId},
          ));
          await StoreSyncAccess.save(
              link, result['token'] as String, result['expires_at'] as String);
        }, fingerprint: link.fingerprint);
      }
      final token = await StoreSyncAccess.read(link);
      if (token == null) {
        if (automatic) return;
        throw StateError(
            'Active la reprise automatique avec le mot de passe du serveur.');
      }
      attempted = true;
      final api = QsmApiClient(link.address, fingerprint: link.fingerprint);
      try {
        final acknowledged = await _db.rawQuery('''
          SELECT MAX(server_position) AS position FROM qsm_outgoing_operations WHERE store_id = ?
        ''', [link.storeId]);
        final checkpoint =
            max(start, acknowledged.single['position'] as int? ?? 0);
        // Check that the server still has the acknowledged history before sending.
        await _changes(api, token, link, checkpoint, limit: 1);
        var purchaseSync = false;
        var customerSync = false;
        if (link.fingerprint != null &&
            (await _db.query('qsm_mobile_host',
                    where: 'store_id = ?', whereArgs: [link.storeId]))
                .isEmpty) {
          final catalogue = storeObject(await api.send(
            'GET',
            '$_path/catalogue',
            token: token,
            query: {'store_id': link.storeId},
          ));
          purchaseSync = catalogue['purchase_sync'] == true &&
              {'OWNER', 'STOCK_KEEPER'}.contains(link.role);
          customerSync = catalogue['customer_sync'] == true &&
              {'OWNER', 'CASHIER'}.contains(link.role);
          try {
            await _db.transaction((txn) async {
              await session.check(permission, executor: txn);
              await StoreStartingStock.refreshCatalogue(txn, catalogue);
            });
          } on StateError catch (error) {
            await _saveFeedStatus(
                link, 'Catalogue du magasin · ${error.message}');
            return;
          }
        }
        await StoreOfflineStock.refresh(_db, api, token, link);
        await StoreConflictJournal.exchange(_db, api, token, link);
        await _push(api, token, link,
            purchaseSync: purchaseSync, customerSync: customerSync);
        final pulled = await _pull(api, token, link, start);
        if (pulled && purchaseSync && session.can('purchases.manage')) {
          await _purchases(api, token, link);
        }
        if (pulled && customerSync && session.can('customers.manage')) {
          await _customers(api, token, link);
        }
        await StoreConflictJournal.exchange(_db, api, token, link,
            reportsOnly: true);
      } on QsmApiException catch (error) {
        if (error.code == 'DEVICE_SYNC_ACCESS_REQUIRED') {
          await StoreSyncAccess.invalidate(link, token);
        }
        if (error.code != 'STORE_CURSOR_CHANGED') rethrow;
        await _saveFeedStatus(link, error.message);
      } finally {
        api.close();
      }
    } finally {
      _syncing.remove(_db);
      if (attempted) updates.value++;
    }
  }

  Future<void> _push(QsmApiClient api, String token, StoreDeviceLink link,
      {required bool purchaseSync, required bool customerSync}) async {
    final pending = await _db.query('qsm_outgoing_operations',
        where: "store_id = ? AND state = 'PENDING'",
        whereArgs: [link.storeId],
        orderBy: 'rowid');
    for (final row in pending) {
      if (!purchaseSync && isPurchaseOperation(row['kind'])) continue;
      final id = row['id'] as String;
      final operation = storeObject(jsonDecode(row['payload'] as String));
      final deferredSale = row['kind'] == 'SALE' && operation['credit'] != null
          ? operation
          : null;
      final customerOperationPending = deferredSale != null ||
          row['kind'] == creditPaymentOperation ||
          row['kind'] == customerOperation;
      if (customerOperationPending && !customerSync) continue;
      if (row['server_login'] != link.login) {
        await _flag(link, row,
            'Vérifie le compte associé avant de partager cette opération.',
            deferredSale: deferredSale);
        continue;
      }
      _Row response;
      try {
        response = storeObject(await api.send(
          'POST',
          '$_path/operations',
          token: token,
          body: {'store_id': link.storeId, ...operation},
        ));
      } on QsmApiException catch (error) {
        if (!_rejected.contains(error.code)) rethrow;
        await _flag(link, row, error.message,
            retryable:
                !customerOperationPending && _retryable.contains(error.code),
            deferredSale: deferredSale);
        continue;
      }
      final position = response['position'] as int;
      if (position <= 0 || storeObject(response['operation'])['id'] != id) {
        throw const QsmApiException(
            'STORE_RESPONSE', 'Accusé de réception du magasin invalide.');
      }
      await _db.update(
          'qsm_outgoing_operations',
          {
            'state': 'SYNCED',
            'server_position': position,
          },
          where: "store_id = ? AND id = ? AND state = 'PENDING'",
          whereArgs: [link.storeId, id]);
    }
  }

  Future<void> _flag(StoreDeviceLink link, _Row row, String reason,
          {bool retryable = false, _Row? deferredSale}) =>
      _db.transaction((txn) async {
        final changed = await txn.update(
            'qsm_outgoing_operations',
            {
              'state': 'REVIEW',
              'review_reason': reason,
            },
            where: "store_id = ? AND id = ? AND state = 'PENDING'",
            whereArgs: [link.storeId, row['id']]);
        if (changed == 1) {
          if (deferredSale != null) {
            final quota = storeObject(deferredSale['offline_sale']);
            await StoreOfflineStock.releaseRejectedSale(
                txn,
                quota['device_id'] as String,
                quota['register_id'] as String,
                (deferredSale['stock'] as List).map(storeObject).toList());
          }
          await StoreConflictJournal.outgoing(txn, link, row, reason,
              retryable: retryable);
        }
      });

  Future<_Row> _changes(
          QsmApiClient api, String token, StoreDeviceLink link, int after,
          {int limit = 100}) async =>
      storeObject(await api.send(
        'GET',
        '$_path/changes',
        token: token,
        query: {
          'store_id': link.storeId,
          'after': '$after',
          'limit': '$limit',
        },
      ));

  Future<bool> _pull(
      QsmApiClient api, String token, StoreDeviceLink link, int cursor) async {
    while (true) {
      final page = await _changes(api, token, link, cursor);
      final changes = (page['changes'] as List).map(storeObject);
      final more = page['has_more'] as bool;
      if (more && changes.isEmpty) {
        await _saveFeedStatus(
            link, 'Le journal du magasin contient une page incomplète.');
        return false;
      }
      for (final change in changes) {
        final operation = storeObject(change['operation']);
        final reference = operation['reference'] as String;
        try {
          final position = change['position'] as int;
          if (position != cursor + 1) {
            throw StateError(
                'Le journal du magasin comporte une position manquante.');
          }
          await _db.transaction((txn) async {
            await session.check(permission, executor: txn);
            await _apply(txn, link, position, change, operation);
            final updated = await txn.update(
                'qsm_starting_stock', {'feed_position': position},
                where: 'store_id = ? AND feed_position = ?',
                whereArgs: [link.storeId, cursor]);
            if (updated != 1) throw StateError('Le stock de départ a changé.');
          });
          cursor = position;
        } on StateError catch (error) {
          await _db.transaction((txn) => StoreConflictJournal.incoming(
              txn, link, change, operation, error.message));
          await _saveFeedStatus(
              link, 'Journal du magasin · $reference · ${error.message}');
          return false;
        }
      }
      if (!more) {
        await _saveFeedStatus(link, null);
        return true;
      }
    }
  }

  Future<void> _apply(Transaction txn, StoreDeviceLink link, int position,
      _Row change, _Row operation) async {
    final id = operation['id'] as String;
    final acknowledged = await txn.query('qsm_outgoing_operations',
        columns: ['id', 'server_position'],
        where: 'store_id = ? AND (id = ? OR server_position = ?)',
        whereArgs: [link.storeId, id, position]);
    if (acknowledged.isNotEmpty &&
        (acknowledged.length != 1 ||
            acknowledged.single['id'] != id ||
            acknowledged.single['server_position'] != position)) {
      throw StateError(
          'L’opération reçue diffère de la confirmation enregistrée sur cet appareil.');
    }

    final reference = operation['reference'] as String;
    final kind = operation['kind'] as String;
    final name = change['actor'] as String;
    final date = DateTime.tryParse(change['accepted_at'] as String)?.toUtc();
    if (date == null) {
      throw StateError('Date de l’opération du magasin illisible.');
    }

    final linkedReceipt =
        kind == 'RECEIPT' && operation['purchase_receipt'] == true;
    // The host posts linked receipts in the same transaction that accepts them.
    final onHost = linkedReceipt &&
        (await txn.query('qsm_mobile_host',
                columns: ['store_id'],
                where: 'store_id = ? AND device_id = ?',
                whereArgs: [link.storeId, link.deviceId]))
            .isNotEmpty;
    if (linkedReceipt ? !onHost : acknowledged.isEmpty) {
      for (final line in (operation['stock'] as List).map(storeObject)) {
        final product =
            await _localId(txn, 'products', line['product_id'] as String);
        final location = await _localId(
            txn, 'stock_locations', line['location_id'] as String);
        final delta = double.tryParse(line['quantity'].toString());
        if (delta == null || !delta.isFinite || delta == 0) {
          throw StateError('Quantité du magasin illisible.');
        }
        final note = 'Magasin · $name · ${date.toIso8601String()}';
        if (delta > 0) {
          await StockLedger.deposit(txn,
              productId: product,
              locationId: location,
              portion: StockPortion(delta),
              movement: switch (kind) {
                'RECEIPT' => 'RECEIPT',
                'TRANSFER' => 'TRANSFER_IN',
                _ => 'ADJUSTMENT_IN',
              },
              reference: reference,
              note: note,
              lineId: linkedReceipt ? line['receipt_line_id'] as String : null,
              storeShared: true);
        } else {
          await StockLedger.withdraw(txn,
              productId: product,
              locationId: location,
              quantity: -delta,
              movement: switch (kind) {
                'SALE' => 'ISSUE',
                'TRANSFER' => 'TRANSFER_OUT',
                _ => 'ADJUSTMENT_OUT',
              },
              reference: reference,
              note: note,
              selectLot: true,
              selectSerial: true,
              storeShared: true);
        }
      }
    }

    if (acknowledged.isNotEmpty &&
        (operation['credit_sale'] == true ||
            operation['credit_payment'] == true)) {
      await SharedCreditSubmissions.apply(txn, id,
          reference: reference, acceptedAt: change['accepted_at'] as String);
    }

    if (kind == 'SALE' && operation['document'] != null) {
      await SharedStoreDocuments.applySaleDocument(txn, operation['document'],
          actor: name);
    }
    if (kind == 'DELIVERY' && operation['delivery'] != null) {
      if (!session.can('deliveries.manage')) {
        // Devices whose account cannot manage deliveries only advance the feed.
      } else {
        await SharedStoreDocuments.applyDelivery(txn, operation['delivery'],
            actor: name);
      }
    }
    if (kind == 'CONSIGNMENT' && operation['consignment_return'] != null) {
      await SharedStoreDocuments.applyConsignmentReturn(
        txn,
        operation['consignment_return'],
        operationId: id,
        storeId: link.storeId,
        actor: name,
        acceptedAt: change['accepted_at'] as String,
      );
    } else if (kind == 'CONSIGNMENT') {
      throw StateError('Synchronise le retour de consigne avec un accès Caisse.');
    }

    for (final payment in (operation['payments'] as List).map(storeObject)) {
      final paymentId = payment['id'] as String;
      final amount = payment['amount_minor'] as int;
      if (amount <= 0 || !paymentMethods.containsKey(payment['method'])) {
        throw StateError('Règlement du magasin invalide.');
      }
      final existing = await txn.query('qsm_shared_payments',
          columns: ['id'], where: 'id = ?', whereArgs: [paymentId], limit: 1);
      if (existing.isNotEmpty) {
        throw StateError(
            'Ce règlement figure déjà dans le journal local du magasin.');
      }
      await txn.insert('qsm_shared_payments', {
        'id': paymentId,
        'store_id': link.storeId,
        'position': position,
        'operation_id': id,
        'sale_id': kind == 'SALE' ? id : operation['sale_id'],
        'reference': reference,
        'actor': name,
        'accepted_at': date.toIso8601String(),
        'method': payment['method'],
        'amount_minor': amount,
      });
    }
  }

  Future<void> _purchases(
      QsmApiClient api, String token, StoreDeviceLink link) async {
    final source = await _source(_db);
    final through = source?['feed_position'] as int?;
    if (through == null || source?['store_id'] != link.storeId) return;
    final after = source?['purchases_position'] as int?;
    final batch = storeObject(
        await api.send('GET', '$_path/purchases', token: token, query: {
      'store_id': link.storeId,
      'through': '$through',
      if (after != null) 'after': '$after',
    }));
    final orders = batch['orders'];
    if (orders == null) return;
    final position = batch['position'];
    if (orders is! List ||
        position is! int ||
        position < 0 ||
        position > through ||
        after != null && position <= after) {
      throw const QsmApiException(
          'STORE_RESPONSE', 'Le journal des achats est illisible.');
    }
    try {
      await _db.transaction((txn) async {
        await session.check('purchases.manage', executor: txn);
        final current = await _source(txn);
        if (current?['store_id'] != link.storeId ||
            current?['feed_position'] != through ||
            current?['purchases_position'] != after) {
          throw StateError('La position des achats du magasin a changé.');
        }
        await SharedPurchaseSnapshot.apply(
            txn, link.storeId, orders.map(storeObject).toList());
        await txn.update('qsm_starting_stock', {'purchases_position': position},
            where: 'store_id = ?', whereArgs: [link.storeId]);
      });
    } on StateError catch (error) {
      await _saveFeedStatus(link, 'Achats du magasin · ${error.message}');
    }
  }

  Future<void> _customers(
      QsmApiClient api, String token, StoreDeviceLink link) async {
    final source = await _source(_db);
    final cursor = source?['feed_position'] as int?;
    if (cursor == null || source?['store_id'] != link.storeId) return;
    final oldRevision = source?['customers_revision'] as String?;
    final result = storeObject(
        await api.send('GET', '$_path/customers', token: token, query: {
      'store_id': link.storeId,
      'through': '$cursor',
      if (oldRevision != null) 'known': oldRevision,
    }));
    if (result['data'] == null) return;
    final revision = result['revision'];
    if (revision is! String || !RegExp(r'^[0-9a-f]{64}$').hasMatch(revision)) {
      throw const QsmApiException(
          'STORE_RESPONSE', 'Le registre des clients est illisible.');
    }
    try {
      await _db.transaction((txn) async {
        await session.check('customers.manage', executor: txn);
        final current = await _source(txn);
        if (current?['store_id'] != link.storeId ||
            current?['feed_position'] != cursor ||
            current?['customers_revision'] != oldRevision) {
          throw StateError('Les données du magasin ont changé.');
        }
        await SharedCustomers.applySnapshot(txn, storeObject(result['data']));
        await txn.update('qsm_starting_stock', {'customers_revision': revision},
            where: 'store_id = ?', whereArgs: [link.storeId]);
      });
    } on StateError catch (error) {
      await _saveFeedStatus(link, 'Clients du magasin · ${error.message}');
    }
  }

  Future<String> _localId(
      Transaction txn, String table, String serverId) async {
    final rows = await txn.query(table,
        columns: ['id'],
        where: 'server_id = ? AND active = 1',
        whereArgs: [serverId]);
    if (rows.isEmpty) {
      throw StateError(table == 'products'
          ? 'Un article du magasin manque dans le catalogue local.'
          : 'Un emplacement du magasin manque dans la base locale.');
    }
    return rows.single['id'] as String;
  }

  Future<void> _saveFeedStatus(StoreDeviceLink link, String? error) async {
    await _db.update(
        'qsm_starting_stock',
        {
          'feed_error': error,
          if (error == null) 'last_sync_at': utcNow(),
        },
        where: 'store_id = ?',
        whereArgs: [link.storeId]);
  }

  Future<StoreDeviceLink?> _link(DatabaseExecutor executor) async {
    final rows = await executor.query('qsm_store_devices',
        where: 'device_id = ?', whereArgs: [session.deviceId]);
    return rows.isEmpty ? null : StoreDeviceLink(rows.single);
  }

  Future<_Row?> _source(DatabaseExecutor executor) async =>
      (await executor.query('qsm_starting_stock', where: 'singleton = 1'))
          .singleOrNull;
}
