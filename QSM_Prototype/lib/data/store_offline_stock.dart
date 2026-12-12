import 'package:sqflite/sqflite.dart';

import '../core/network/qsm_api_client.dart';
import 'store_device_repository.dart';

typedef _StockKey = (String productId, String locationId);
typedef _QuotaKey = (String registerId, String productId, String locationId);

class StoreOfflineStock {
  static const _scale = 1000000;
  static const _maxMicros = 999999999999999999;
  static final _decimal = RegExp(r'^(-?)(\d{1,12})(?:\.(\d{1,6}))?$');

  static int? parseMicros(Object? value) {
    final match = _decimal.firstMatch(value.toString());
    if (match == null) return null;
    final micros = int.parse(match[2]!) * _scale +
        int.parse((match[3] ?? '').padRight(6, '0'));
    return match[1] == '-' ? -micros : micros;
  }

  static String quantityText(int micros) {
    final absolute = micros.abs();
    final fraction = (absolute % _scale)
        .toString()
        .padLeft(6, '0')
        .replaceFirst(RegExp(r'0+$'), '');
    return '${micros < 0 ? '−' : ''}${absolute ~/ _scale}${fraction.isEmpty ? '' : ',$fraction'}';
  }

  static Future<void> spend(
    Transaction txn,
    String deviceId,
    String registerId,
    List<Map<String, Object?>> stock,
  ) async {
    final required = <_StockKey, int>{};
    final labels = <_StockKey, String>{};
    for (final line in stock) {
      final key = (line['product_id'] as String, line['location_id'] as String);
      final delta = parseMicros(line['quantity']);
      final previous = required[key] ?? 0;
      if (delta == null || delta >= 0 || previous - delta > _maxMicros) {
        throw StateError(
            'La quantité de cette vente dépasse la précision du quota.');
      }
      required[key] = previous - delta;
      labels[key] = "${line['sku']} à ${line['location_code']}";
    }
    for (final entry in required.entries) {
      final (product, location) = entry.key;
      final amount = entry.value;
      final key = [deviceId, registerId, product, location];
      final changed = await txn.rawUpdate('''
        UPDATE qsm_offline_stock SET used_micros = used_micros + ?
        WHERE device_id = ? AND register_id = ? AND product_id = ? AND location_id = ?
          AND valid = 1 AND granted_micros - used_micros >= ?
      ''', [amount, ...key, amount]);
      if (changed == 1) continue;
      final rows = await txn.rawQuery('''
        SELECT granted_micros - used_micros AS remaining
        FROM qsm_offline_stock
        WHERE device_id = ? AND register_id = ? AND product_id = ?
          AND location_id = ? AND valid = 1
      ''', key);
      final remaining = rows.singleOrNull?['remaining'] as int? ?? 0;
      throw StateError(
        'Quota de caisse insuffisant pour ${labels[entry.key]}. '
        'La caisse peut encore vendre ${quantityText(remaining)} unité(s). '
        'Demande une attribution au responsable et synchronise QSM.',
      );
    }
  }

  static Future<void> refresh(
    Database db,
    QsmApiClient api,
    String token,
    StoreDeviceLink link,
  ) async {
    if (!{'CASHIER', 'OWNER'}.contains(link.role)) return;
    final registers = await db.rawQuery('''
      SELECT r.id AS register_id, r.name, l.server_id AS location_id
      FROM cash_registers r LEFT JOIN stock_locations l ON l.id = r.location_id
      WHERE r.is_active = 1 AND (r.location_id IS NULL OR (l.server_id IS NOT NULL AND l.active = 1))
      ORDER BY r.id
    ''');
    final response = await api.send(
      'PUT',
      '/devices/${link.deviceId}/offline-stock',
      token: token,
      body: {'store_id': link.storeId, 'registers': registers},
    );
    if (response is! List) throw _invalid;
    await db.transaction((txn) => cache(txn, link.deviceId, response));
  }

  static Future<void> releaseRejectedSale(
    Transaction txn,
    String deviceId,
    String registerId,
    List<Map<String, Object?>> stock,
  ) async {
    for (final line in stock) {
      final delta = parseMicros(line['quantity']);
      if (delta == null || delta >= 0) {
        throw StateError('Réservation de stock du crédit invalide.');
      }
      final changed = await txn.rawUpdate('''
        UPDATE qsm_offline_stock SET used_micros = used_micros + ?
        WHERE device_id = ? AND register_id = ? AND product_id = ? AND location_id = ?
          AND used_micros >= ?
      ''', [delta, deviceId, registerId, line['product_id'], line['location_id'], -delta]);
      if (changed != 1) {
        throw StateError('Vérifie le quota de la vente à crédit refusée.');
      }
    }
  }

  static const _invalid = QsmApiException(
    'STORE_RESPONSE',
    'Attributions de stock du serveur illisibles.',
  );

  static Future<void> cache(
      Transaction txn, String deviceId, List<Object?> data) async {
    final received = <_QuotaKey, ({int granted, int used})>{};
    for (final item in data) {
      final row = storeObject(item);
      final granted = parseMicros(row['granted_qty']);
      final used = parseMicros(row['used_qty']);
      if (row['device_id'] != deviceId ||
          granted == null ||
          used == null ||
          granted <= 0 ||
          used < 0 ||
          used > granted) {
        throw _invalid;
      }
      final key = (
        row['register_id'] as String,
        row['product_id'] as String,
        row['location_id'] as String
      );
      if (received.containsKey(key)) throw _invalid;
      received[key] = (granted: granted, used: used);
    }
    final previous = await txn.query('qsm_offline_stock',
        where: 'device_id = ?', whereArgs: [deviceId]);
    for (final row in previous) {
      final key = (
        row['register_id'] as String,
        row['product_id'] as String,
        row['location_id'] as String
      );
      final current = received.remove(key);
      final granted = row['granted_micros'] as int;
      final used = row['used_micros'] as int;
      // A restored server or conflicting local history cannot grant extra stock.
      final coherent =
          current != null && current.granted >= granted && current.used <= used;
      await txn.update(
          'qsm_offline_stock',
          {
            if (coherent) 'granted_micros': current.granted,
            'valid': coherent ? 1 : 0,
          },
          where:
              'device_id = ? AND register_id = ? AND product_id = ? AND location_id = ?',
          whereArgs: [deviceId, key.$1, key.$2, key.$3]);
    }
    for (final entry in received.entries) {
      final (register, product, location) = entry.key;
      // A fresh installation can import the quota after publishing its own
      // register. A pre-used allocation needs its original local journal.
      await txn.insert('qsm_offline_stock', {
        'device_id': deviceId,
        'register_id': register,
        'product_id': product,
        'location_id': location,
        'granted_micros': entry.value.granted,
        'valid': entry.value.used == 0 ? 1 : 0,
      });
    }
  }

  static Future<List<Map<String, Object?>>> available(
          DatabaseExecutor db, String deviceId) =>
      db.rawQuery('''
        SELECT r.name AS register_name, p.sku, p.name, p.unit, l.name AS location_name,
          q.valid, q.granted_micros - q.used_micros AS remaining
        FROM qsm_offline_stock q
        JOIN cash_registers r ON r.id = q.register_id AND r.is_active = 1
        JOIN products p ON p.server_id = q.product_id AND p.active = 1
        JOIN stock_locations l ON l.server_id = q.location_id AND l.active = 1
        WHERE q.device_id = ? ORDER BY r.name, p.sku, l.name
      ''', [deviceId]);
}
