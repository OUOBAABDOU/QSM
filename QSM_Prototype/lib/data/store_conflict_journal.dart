import 'dart:convert';

import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../core/network/qsm_api_client.dart';
import 'operation_transaction.dart';
import 'store_device_repository.dart';

typedef _Row = Map<String, Object?>;

class StoreConflictJournal {
  static Future<void> outgoing(Transaction txn, StoreDeviceLink link,
      Map<String, Object?> row, String reason,
      {bool retryable = false}) async {
    final user = await txn.query('qsm_users',
        columns: ['display_name'],
        where: 'id = ?',
        whereArgs: [row['actor_user_id']]);
    await _record(
      txn,
      link,
      operation: row['id'] as String,
      direction: 'OUTGOING',
      reference: row['reference'] as String,
      author: user.singleOrNull?['display_name'] as String? ?? link.login,
      reason: reason,
      evidence: storeObject(
          jsonDecode((row['evidence'] ?? row['payload']) as String)),
      retryable: retryable,
    );
  }

  static Future<void> incoming(
    Transaction txn,
    StoreDeviceLink link,
    Map<String, Object?> change,
    Map<String, Object?> operation,
    String reason,
  ) async {
    final id = operation['id'] as String;
    final existing = await txn.query('qsm_store_conflicts',
        columns: ['id'],
        where:
            "store_id = ? AND device_id = ? AND operation_id = ? AND direction = 'INCOMING'",
        whereArgs: [link.storeId, link.deviceId, id],
        limit: 1);
    if (existing.isNotEmpty) return;
    await _record(
      txn,
      link,
      operation: id,
      direction: 'INCOMING',
      reference: operation['reference'] as String,
      author: change['actor'] as String,
      reason: reason,
      evidence: operation,
    );
  }

  static Future<void> _record(
    Transaction txn,
    StoreDeviceLink link, {
    required String operation,
    required String direction,
    required String reference,
    required String author,
    required String reason,
    required _Row evidence,
    bool retryable = false,
  }) async {
    final stock = (evidence['stock'] as List? ?? const []).cast<_Row>();
    final payments = (evidence['payments'] as List? ?? const []).cast<_Row>();
    await txn.insert('qsm_store_conflicts', {
      'id': const Uuid().v4(),
      'store_id': link.storeId,
      'device_id': link.deviceId,
      'operation_id': operation,
      'direction': direction,
      'reference': _text(reference, 240, operation),
      'author': _text(author, 120, link.login),
      'reason': _text(reason, 800, 'Opération à vérifier.'),
      'retryable': retryable ? 1 : 0,
      'evidence': jsonEncode({
        'kind': evidence['kind'],
        'stock': [
          for (final line in stock.take(500))
            {
              'product_id': line['product_id'],
              'location_id': line['location_id'],
              'quantity': _text(line['quantity'].toString(), 40, '?'),
              if (line['sku'] case final String sku)
                'sku': _text(sku, 100, '?'),
              if (line['location_code'] case final String code)
                'location_code': _text(code, 80, '?'),
            },
        ],
        'payments': payments.take(50).toList(),
        if (stock.length > 500) 'stock_count': stock.length,
        if (payments.length > 50) 'payment_count': payments.length,
      }),
    });
  }

  static String _text(String value, int limit, String fallback) {
    final normalized = value.trim();
    return normalized.isEmpty
        ? fallback
        : String.fromCharCodes(normalized.runes.take(limit));
  }

  static Future<void> exchange(
      Database db, QsmApiClient api, String token, StoreDeviceLink link,
      {bool reportsOnly = false}) async {
    if (!reportsOnly) {
      // Include reviews already recorded by lot 3 or reported under an older installation.
      await db.transaction((txn) async {
        final rows = await txn.rawQuery('''
          SELECT o.* FROM qsm_outgoing_operations o
          WHERE o.store_id = ? AND o.state = 'REVIEW' AND NOT EXISTS (
            SELECT 1 FROM qsm_store_conflicts c WHERE c.store_id = o.store_id
            AND c.device_id = ? AND c.operation_id = o.id AND c.direction = 'OUTGOING'
          ) ORDER BY o.rowid LIMIT 20
        ''', [link.storeId, link.deviceId]);
        for (final row in rows) {
          await outgoing(txn, link, row, row['review_reason'] as String);
        }
      });
    }
    final reports = await db.query('qsm_store_conflicts',
        where: 'store_id = ? AND device_id = ? AND reported = 0',
        whereArgs: [link.storeId, link.deviceId],
        orderBy: 'rowid',
        limit: 1);
    final awaiting = reportsOnly
        ? const <String>[]
        : (await db.query('qsm_store_conflicts',
                columns: ['id'],
                where:
                    'store_id = ? AND device_id = ? AND reported = 1 AND decision IS NULL',
                whereArgs: [link.storeId, link.deviceId],
                orderBy: 'checked_at, rowid',
                limit: 200))
            .map((row) => row['id'] as String)
            .toList();
    if (reports.isEmpty && awaiting.isEmpty) return;
    final result = storeObject(await api.send(
      'POST',
      '/devices/${link.deviceId}/conflicts/exchange',
      token: token,
      body: {
        'store_id': link.storeId,
        'awaiting': awaiting,
        'reports': [
          for (final row in reports)
            {
              for (final key in [
                'id',
                'operation_id',
                'direction',
                'reference',
                'author',
                'reason'
              ])
                key: row[key],
              'evidence': jsonDecode(row['evidence'] as String),
              'retryable': row['retryable'] == 1,
            }
        ],
      },
    ));
    await db.transaction((txn) async {
      const scope = 'id = ? AND store_id = ? AND device_id = ?';
      final now = utcNow();
      final confirmed = (result['confirmed'] as List).cast<String>();
      for (final id in [...confirmed, ...awaiting]) {
        await txn.update(
            'qsm_store_conflicts', {'reported': 1, 'checked_at': now},
            where: scope, whereArgs: [id, link.storeId, link.deviceId]);
      }
      for (final data in (result['decisions'] as List).map(storeObject)) {
        final args = [data['id'], link.storeId, link.deviceId];
        final row = (await txn.query('qsm_store_conflicts',
                where: '$scope AND decision IS NULL', whereArgs: args))
            .singleOrNull;
        if (row == null) continue;
        final decision = data['decision'];
        if (decision == 'RETRY' &&
            row['direction'] == 'OUTGOING' &&
            row['retryable'] == 1) {
          await txn.update(
              'qsm_outgoing_operations',
              {
                'state': 'PENDING',
                'review_reason': null,
              },
              where: "store_id = ? AND id = ? AND state = 'REVIEW'",
              whereArgs: [link.storeId, row['operation_id']]);
        }
        await txn.update(
            'qsm_store_conflicts',
            {
              'decision': decision,
              'decision_note': data['decision_note'],
              'decided_at': data['decided_at'],
            },
            where: scope,
            whereArgs: args);
      }
    });
  }
}
