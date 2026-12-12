import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import 'money.dart';
import 'operation_transaction.dart';
import 'stock_ledger.dart';

typedef _Json = Map<String, Object?>;
typedef _BalanceKey = (String productId, String locationId);

class StoreStartingStock {
  StoreStartingStock(Map<String, Object?> data)
      : storeId = (data['device'] as _Json)['store_id'] as String,
        deviceId = (data['device'] as _Json)['device_id'] as String,
        capturedAt = DateTime.parse(data['captured_at'] as String).toUtc(),
        position = data['position'] as int,
        _locations = (data['locations'] as List).cast<_Json>().toList(),
        _products = (data['products'] as List).cast<_Json>().toList(),
        _balances = (data['balances'] as List).cast<_Json>().toList();

  final String storeId, deviceId;
  final DateTime capturedAt;
  final int position;
  final List<_Json> _locations, _products, _balances;

  int get locationCount => _locations.length;
  int get productCount => _products.length;

  // Keep catalogue, location links and opening movements in the caller's
  // transaction. A single conflict must leave the local base as it was.
  Future<void> apply(Transaction txn, {bool verifyOnly = false}) async {
    if (position < 0) {
      throw StateError('Position du journal du magasin invalide.');
    }
    final locations = <String, _Json>{
      for (final row in _locations) row['id'] as String: row,
    };
    final products = <String, _Json>{
      for (final row in _products) row['id'] as String: row,
    };
    if (locations.length != _locations.length ||
        products.length != _products.length) {
      throw StateError(
          'La base du magasin contient des identifiants en double.');
    }
    final expected = <_BalanceKey, double>{};
    for (final row in _balances) {
      final product = row['product_id'] as String;
      final location = row['location_id'] as String;
      final key = (product, location);
      if (!products.containsKey(product) ||
          !locations.containsKey(location) ||
          expected.containsKey(key)) {
        throw StateError('La base du magasin contient un solde incohérent.');
      }
      expected[key] = _quantity(row['on_hand_qty']);
    }

    final localLocations = <String, String>{};
    final localProducts = <String, String>{};
    if (verifyOnly) {
      for (final (table, ids) in [
        ('stock_locations', locations.keys),
        ('products', products.keys),
      ]) {
        final rows = await txn.query(table,
            columns: ['server_id'],
            where: 'active = 1 AND server_id IS NOT NULL');
        if (!rows.map((r) => r['server_id']).toSet().containsAll(ids)) {
          throw StateError(
              'Le catalogue ou les emplacements doivent être rapprochés du magasin.');
        }
      }
    } else {
      for (final entry in locations.entries) {
        localLocations[entry.key] = await _linkLocation(txn, entry.value);
      }
      for (final entry in products.entries) {
        localProducts[entry.key] = await _linkProduct(txn, entry.value);
      }
    }

    final existing = await txn.rawQuery('''
      WITH changes AS (
        SELECT product_id, to_location_id AS location_id, quantity AS delta
        FROM stock_movements WHERE to_location_id IS NOT NULL
        UNION ALL
        SELECT product_id, from_location_id, -quantity
        FROM stock_movements WHERE from_location_id IS NOT NULL
      )
      SELECT p.server_id AS product_id, l.server_id AS location_id, l.code AS location_code,
        SUM(changes.delta) AS quantity
      FROM changes
      JOIN products p ON p.id = changes.product_id
      JOIN stock_locations l ON l.id = changes.location_id
      WHERE p.server_id IS NOT NULL
      GROUP BY p.server_id, l.id, l.server_id, l.code
    ''');
    for (final row in existing) {
      final product = row['product_id'] as String;
      final location = row['location_id'] as String?;
      final local = (row['quantity'] as num).toDouble();
      if (!products.containsKey(product)) {
        if (verifyOnly && local.abs() > 0.0000005) {
          throw StateError(
              'Un article avec du stock local manque dans le catalogue du magasin.');
        }
        continue;
      }
      if (location == null || !locations.containsKey(location)) {
        if (local.abs() > 0.0000005) {
          throw StateError(
            'Le stock de ${products[product]!['sku']} à ${row['location_code']} doit être rapproché du magasin.',
          );
        }
        continue;
      }
      final remote = expected.remove((product, location)) ?? 0;
      if ((local - remote).abs() > 0.0000005) {
        final sku = products[product]!['sku'];
        final code = locations[location]!['code'];
        throw StateError(
          'Écart de stock pour $sku à $code. Le téléphone indique $local et le magasin $remote.',
        );
      }
    }
    for (final entry in expected.entries) {
      if (entry.value == 0) continue;
      if (verifyOnly) {
        final sku = products[entry.key.$1]!['sku'];
        final code = locations[entry.key.$2]!['code'];
        throw StateError(
            'Écart de stock pour $sku à $code. Le magasin indique ${entry.value}.');
      }
      await StockLedger.deposit(
        txn,
        productId: localProducts[entry.key.$1]!,
        locationId: localLocations[entry.key.$2]!,
        portion: StockPortion(entry.value),
        movement: 'OPENING',
        fromStoreSnapshot: true,
        reference: 'STOCK-DE-DEPART',
        note: 'Solde du magasin au ${capturedAt.toIso8601String()}',
      );
    }
  }

  static Future<void> refreshCatalogue(
      Transaction txn, Map<String, Object?> data) async {
    final locations = (data['locations'] as List).cast<_Json>();
    final products = (data['products'] as List).cast<_Json>();
    if (locations.map((row) => row['id']).toSet().length != locations.length ||
        products.map((row) => row['id']).toSet().length != products.length) {
      throw StateError(
          'Le catalogue contient plusieurs fois le même identifiant.');
    }
    for (final location in locations) {
      await _linkLocation(txn, location);
    }
    await txn.rawDelete('''
      DELETE FROM qsm_shared_product_codes WHERE product_id IN (
        SELECT id FROM products WHERE server_id IS NOT NULL
      )
    ''');
    final ids = <String>[];
    for (final product in products) {
      ids.add(await _linkProduct(txn, product, refresh: true));
    }
    for (final (index, product) in products.indexed) {
      for (final code in (product['codes'] as List).cast<_Json>()) {
        await _addCode(txn, ids[index], product['sku'] as String,
            product['stock_unit'] as String, code);
      }
    }
  }

  static Future<String> _linkLocation(Transaction txn, _Json remote) async {
    final serverId = remote['id'] as String;
    final code = remote['code'] as String;
    final type = remote['location_type'] as String;
    final existing = await txn.query(
      'stock_locations',
      where: 'code = ? COLLATE NOCASE',
      whereArgs: [code],
    );
    if (existing.length > 1) {
      throw StateError('Plusieurs emplacements locaux portent le code $code.');
    }
    if (existing.isEmpty) {
      final id = const Uuid().v4();
      await txn.insert('stock_locations', {
        'id': id,
        'server_id': serverId,
        'code': code,
        'name': remote['name'],
        'location_type': type,
        'created_at': utcNow(),
      });
      return id;
    }
    final row = existing.single;
    if (row['active'] != 1 ||
        row['location_type'] != type ||
        (row['server_id'] != null && row['server_id'] != serverId)) {
      throw StateError(
          'L’emplacement local $code ne correspond pas au magasin.');
    }
    final id = row['id'] as String;
    await txn.update('stock_locations', {'server_id': serverId},
        where: 'id = ?', whereArgs: [id]);
    return id;
  }

  static Future<String> _linkProduct(Transaction txn, _Json remote,
      {bool refresh = false}) async {
    final sku = remote['sku'] as String;
    final serverId = remote['id'] as String;
    final unit = remote['stock_unit'] as String;
    final amount = remote['retail_minor'] as int;
    final price = amount / 100;
    if (amountInMinorUnits(price) != amount) {
      throw StateError(
          'Le prix de $sku dépasse la précision de la base locale.');
    }
    final codes = (remote['codes'] as List).cast<_Json>();
    final existing = await txn.query('products',
        where: refresh
            ? 'sku = ? COLLATE NOCASE OR server_id = ?'
            : 'sku = ? COLLATE NOCASE',
        whereArgs: [sku, if (refresh) serverId]);
    if (existing.length > 1) {
      throw StateError(
          'La référence $sku est déjà utilisée par un autre article local.');
    }
    final row = existing.singleOrNull;
    final alreadyLinked = refresh && row?['server_id'] == serverId;
    if (row != null &&
        (row['active'] != 1 ||
            (row['unit'] as String).toLowerCase() != unit.toLowerCase() ||
            !alreadyLinked &&
                amountInMinorUnits(row['sale_price'] as num) != amount ||
            (row['server_id'] != null && row['server_id'] != serverId))) {
      throw StateError(
          'Vérifie l’état, l’unité ou le prix local de $sku avant de reprendre le stock.');
    }
    final id = row?['id'] as String? ?? const Uuid().v4();
    final mainCode = codes
        .where((code) =>
            (code['unit'] as String).toLowerCase() == unit.toLowerCase() &&
            _quantity(code['stock_factor']) == 1)
        .firstOrNull;
    if (row == null) {
      final now = utcNow();
      await txn.insert('products', {
        'id': id,
        'server_id': serverId,
        'sku': sku,
        'name': remote['name'],
        'barcode': mainCode?['code'],
        'unit': unit,
        'sale_price': price,
        'created_at': now,
        'updated_at': now,
      });
    } else {
      await txn.update(
          'products',
          {
            'server_id': serverId,
            if (refresh) ...{
              'sku': sku,
              'name': remote['name'],
              'sale_price': price,
              'barcode': mainCode?['code'],
            },
          },
          where: 'id = ?',
          whereArgs: [id]);
    }
    if (!refresh) {
      for (final code in codes) {
        await _addCode(txn, id, sku, unit, code);
      }
    }
    return id;
  }

  static Future<void> _addCode(
    Transaction txn,
    String id,
    String sku,
    String baseUnit,
    _Json remote,
  ) async {
    final code = remote['code'] as String;
    final unit = remote['unit'] as String;
    final factor = _quantity(remote['stock_factor']);
    final collision = await txn.query('products',
        columns: ['sku'],
        where: 'barcode = ? AND id != ?',
        whereArgs: [code, id],
        limit: 1);
    if (collision.isNotEmpty) {
      throw StateError(
          'Le code $code de $sku est déjà utilisé par ${collision.first['sku']}.');
    }
    if (unit.toLowerCase() == baseUnit.toLowerCase()) {
      if (factor != 1) {
        throw StateError(
            'Le code $code de $sku a une conversion incompatible avec l’unité de stock.');
      }
    } else {
      final rows = await txn.query('product_unit_conversions',
          where: 'product_id = ? AND name = ? COLLATE NOCASE',
          whereArgs: [id, unit]);
      if (rows.isEmpty) {
        await txn.insert('product_unit_conversions', {
          'id': const Uuid().v4(),
          'product_id': id,
          'name': unit,
          'stock_factor': factor,
        });
      } else if ((rows.single['stock_factor'] as num).toDouble() != factor) {
        throw StateError(
            'La conversion $unit de $sku diffère de celle du magasin.');
      }
    }
    await txn.insert('qsm_shared_product_codes', {
      'code': code,
      'product_id': id,
      'unit': unit,
      'stock_factor': factor,
    });
  }
}

double _quantity(Object? raw) {
  final value = double.tryParse(raw.toString());
  if (value == null || !value.isFinite || value < 0) {
    throw const FormatException('Quantité du magasin illisible.');
  }
  return value;
}
