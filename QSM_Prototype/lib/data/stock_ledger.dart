import 'dart:math';

import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import 'mobile_store_scope.dart';
import 'operation_transaction.dart';

class StockPortion {
  const StockPortion(this.quantity, {this.lotId, this.serialId});

  final double quantity;
  final String? lotId, serialId;
}

class StockLedger {
  static Future<void> requireLocation(DatabaseExecutor db, String id) async {
    if ((await db.query('stock_locations',
            columns: ['id'], where: 'id = ? AND active = 1', whereArgs: [id]))
        .isEmpty) {
      throw StateError('Emplacement de stock introuvable ou inactif.');
    }
  }

  static Future<List<StockPortion>> available(
      DatabaseExecutor db, String productId, String locationId) async {
    final rows = await db.rawQuery('''
      WITH reserved AS (
        SELECT lot_id, serial_id, SUM(quantity) AS quantity
        FROM sale_reserved_stock WHERE product_id = ? AND location_id = ?
        GROUP BY lot_id, serial_id
      )
      SELECT m.lot_id, m.serial_id,
        SUM(CASE WHEN m.to_location_id = ? THEN m.quantity ELSE 0 END -
            CASE WHEN m.from_location_id = ? THEN m.quantity ELSE 0 END) -
          COALESCE(r.quantity, 0) AS amount
      FROM stock_movements m LEFT JOIN stock_lots l ON l.id = m.lot_id
      LEFT JOIN reserved r ON r.lot_id IS m.lot_id AND r.serial_id IS m.serial_id
      WHERE m.product_id = ? AND (m.from_location_id = ? OR m.to_location_id = ?)
      GROUP BY m.lot_id, m.serial_id HAVING amount > 0
      ORDER BY (m.serial_id IS NOT NULL), (m.lot_id IS NOT NULL),
        (l.expiry_date IS NULL), l.expiry_date, l.received_at, m.serial_id
    ''', [
      productId,
      locationId,
      locationId,
      locationId,
      productId,
      locationId,
      locationId
    ]);
    return rows
        .map((row) => StockPortion((row['amount'] as num).toDouble(),
            lotId: row['lot_id'] as String?,
            serialId: row['serial_id'] as String?))
        .toList();
  }

  static Future<List<StockPortion>> allocate(
    DatabaseExecutor db, {
    required String productId,
    required String locationId,
    required double quantity,
    bool selectLot = false,
    String? lotId,
    bool selectSerial = false,
    String? serialId,
  }) async {
    if (!quantity.isFinite || quantity <= 0)
      throw ArgumentError('Quantité positive obligatoire.');
    await requireLocation(db, locationId);
    final buckets = await available(db, productId, locationId);
    final portions = <StockPortion>[];
    var remaining = quantity;
    final tolerance = quantity * 1e-12;
    for (final bucket in buckets) {
      if ((selectLot && lotId != bucket.lotId) ||
          (selectSerial && serialId != bucket.serialId)) continue;
      if (bucket.serialId != null && remaining < 1 - tolerance) continue;
      final used =
          bucket.serialId == null ? min(bucket.quantity, remaining) : 1.0;
      portions.add(
          StockPortion(used, lotId: bucket.lotId, serialId: bucket.serialId));
      remaining -= used;
      if (remaining <= tolerance) break;
    }
    if (portions.isEmpty || remaining > tolerance) {
      throw StateError(
          'Stock disponible insuffisant ou article sérialisé à traiter à l’unité.');
    }
    return portions;
  }

  static Future<List<StockPortion>> withdraw(
    Transaction txn, {
    required String productId,
    required String locationId,
    required double quantity,
    required String movement,
    String? reference,
    String? note,
    String? lineId,
    String serialStatus = 'OUT',
    bool selectLot = false,
    String? lotId,
    bool selectSerial = false,
    String? serialId,
    bool storeShared = false,
  }) async {
    final portions = await allocate(txn,
        productId: productId,
        locationId: locationId,
        quantity: quantity,
        selectLot: selectLot,
        lotId: lotId,
        selectSerial: selectSerial,
        serialId: serialId);
    for (final portion in portions) {
      final serial = portion.serialId;
      if (serial != null) {
        final updated = await txn.update(
            'stock_serial_numbers',
            {
              'status': serialStatus,
              'current_location_id': null,
              'updated_at': utcNow(),
            },
            where: "id = ? AND current_location_id = ? AND status = 'IN_STOCK'",
            whereArgs: [serial, locationId]);
        if (updated != 1)
          throw StateError(
              'Ce numéro de série est indisponible à cet emplacement.');
      }
      await _movement(txn, productId, portion, movement, locationId, null,
          reference, note, lineId, storeShared: storeShared);
    }
    return portions;
  }

  static Future<String> deposit(
    Transaction txn, {
    required String productId,
    required String locationId,
    required StockPortion portion,
    required String movement,
    String? reference,
    String? note,
    String? lineId,
    bool storeShared = false,
  }) async {
    if (!portion.quantity.isFinite || portion.quantity <= 0)
      throw ArgumentError('Quantité invalide.');
    await requireLocation(txn, locationId);
    if (portion.lotId != null &&
        (await txn.query('stock_lots',
                columns: ['id'],
                where: 'id = ? AND product_id = ?',
                whereArgs: [portion.lotId, productId]))
            .isEmpty) {
      throw StateError('Le lot ne correspond pas au produit.');
    }
    final serial = portion.serialId;
    if (serial != null) {
      if (portion.quantity != 1)
        throw ArgumentError('Un numéro de série correspond à une unité.');
      final changed = await txn.update(
          'stock_serial_numbers',
          {
            'status': 'IN_STOCK',
            'current_location_id': locationId,
            'updated_at': utcNow(),
          },
          where:
              "id = ? AND product_id = ? AND lot_id IS ? AND status != 'IN_STOCK'",
          whereArgs: [serial, productId, portion.lotId]);
      if (changed != 1)
        throw StateError('Numéro de série invalide ou déjà en stock.');
    }
    return _movement(txn, productId, portion, movement, null, locationId,
        reference, note, lineId,
        storeShared: storeShared);
  }

  static Future<String> record(
    Transaction txn, {
    required String productId,
    required String movement,
    required double quantity,
    String? fromLocationId,
    String? toLocationId,
    String? reference,
    String? note,
  }) =>
      _movement(txn, productId, StockPortion(quantity), movement,
          fromLocationId, toLocationId, reference, note, null);

  static Future<String> _movement(
      Transaction txn,
      String product,
      StockPortion portion,
      String type,
      String? from,
      String? to,
      String? reference,
      String? note,
      String? line,
      {bool storeShared = false}) async {
    if (portion.lotId != null ||
        portion.serialId != null ||
        !{'RECEIPT', 'ISSUE'}.contains(type) && !storeShared) {
      await MobileStoreScope.requireStandaloneStock(txn, 'Ce mouvement');
    }
    final id = const Uuid().v4();
    final row = <String, Object?>{
      'id': id,
      'product_id': product,
      'quantity': portion.quantity,
      'movement_type': type,
      'from_location_id': from,
      'to_location_id': to,
      'reference': reference,
      'note': note,
      'created_at': utcNow(),
    };
    if (await _hasColumn(txn, 'stock_movements', 'lot_id')) {
      row['lot_id'] = portion.lotId;
      row['serial_id'] = portion.serialId;
      row['source_line_id'] = line;
    }
    await txn.insert('stock_movements', row);
    return id;
  }

  static Future<bool> _hasColumn(
      DatabaseExecutor db, String table, String column) async {
    final rows = await db.rawQuery('PRAGMA table_info($table)');
    return rows.any((row) => row['name'] == column);
  }
}
