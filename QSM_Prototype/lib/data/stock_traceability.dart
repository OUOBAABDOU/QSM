import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import 'operation_transaction.dart';
import 'security_repository.dart';
import 'stock_ledger.dart';

class StockTraceability {
  StockTraceability(this.session);
  final QsmSession session;
  Database get _db => session.repository.db;

  Future<List<Map<String, Object?>>> lots() async {
    await session.check('stock.read');
    return _db.rawQuery('''
      SELECT l.*, p.sku, p.name AS product_name FROM stock_lots l
      JOIN products p ON p.id = l.product_id ORDER BY l.expiry_date IS NULL, l.expiry_date
    ''');
  }

  Future<List<Map<String, Object?>>> serials() async {
    await session.check('stock.read');
    return _db.rawQuery('''
      SELECT s.*, p.sku, p.name AS product_name, l.name AS location_name FROM stock_serial_numbers s
      JOIN products p ON p.id = s.product_id
      LEFT JOIN stock_locations l ON l.id = s.current_location_id ORDER BY s.created_at DESC
    ''');
  }

  Future<String> createLot(String product, String number,
      {String? expiry}) async {
    if (number.trim().isEmpty ||
        (expiry != null && DateTime.tryParse(expiry) == null)) {
      throw ArgumentError(
          'Numéro de lot obligatoire et date de péremption valide.');
    }
    return _db.transaction((txn) async {
      await session.check('stock.adjust', executor: txn);
      final id = const Uuid().v4();
      await txn.insert('stock_lots', {
        'id': id,
        'product_id': product,
        'lot_number': number.trim(),
        'expiry_date': expiry,
        'received_at': utcNow()
      });
      await session.audit(txn, 'LOT_CREATED', 'stock_lot', id);
      return id;
    });
  }

  Future<void> identifyStock({
    required String product,
    required String location,
    required double quantity,
    String? lotId,
    String? serial,
    required String key,
  }) async {
    if (lotId == null && (serial == null || serial.trim().isEmpty)) {
      throw ArgumentError('Choisir un lot ou saisir un numéro de série.');
    }
    final serialNumber = serial?.trim();
    if (serialNumber != null && (serialNumber.isEmpty || quantity != 1)) {
      throw ArgumentError('Un numéro de série correspond à une unité.');
    }
    await _db.transaction((txn) async {
      await session.check('stock.adjust', executor: txn);
      await once(
          txn,
          'stock.identify',
          key,
          [product, location, quantity, lotId, serialNumber],
          session.userId, () async {
        final id = const Uuid().v4();
        String? sourceLot;
        if (serialNumber != null && lotId != null) {
          final available = await StockLedger.available(txn, product, location);
          if (available.any((part) =>
              part.lotId == lotId &&
              part.serialId == null &&
              part.quantity >= 1)) {
            sourceLot = lotId;
          }
        }
        await StockLedger.withdraw(txn,
            productId: product,
            locationId: location,
            quantity: quantity,
            movement: 'ADJUSTMENT_OUT',
            selectLot: true,
            lotId: sourceLot,
            selectSerial: true,
            reference: id,
            note: 'Identification de stock existant');
        String? serialId;
        if (serialNumber != null) {
          serialId = const Uuid().v4();
          await txn.insert('stock_serial_numbers', {
            'id': serialId,
            'product_id': product,
            'serial_number': serialNumber,
            'lot_id': lotId,
            'status': 'OUT',
            'created_at': utcNow(),
            'updated_at': utcNow()
          });
        }
        await StockLedger.deposit(txn,
            productId: product,
            locationId: location,
            portion: StockPortion(quantity, lotId: lotId, serialId: serialId),
            movement: 'ADJUSTMENT_IN',
            reference: id,
            note: 'Identification de stock existant');
        await session.audit(txn, 'STOCK_IDENTIFIED', 'stock', id,
            details: {'lot': lotId, 'serial': serialId, 'quantity': quantity});
        return id;
      });
    });
  }

  Future<void> setThresholds(String product, String location, double minimum,
      double? maximum, int days) async {
    if (!minimum.isFinite ||
        minimum < 0 ||
        (maximum != null && (!maximum.isFinite || maximum < minimum)) ||
        days < 0) {
      throw ArgumentError('Seuils ou délai de péremption invalides.');
    }
    await _db.transaction((txn) async {
      await session.check('stock.adjust', executor: txn);
      await StockLedger.requireLocation(txn, location);
      await txn.insert(
        'stock_alert_rules',
        {
          'product_id': product,
          'location_id': location,
          'minimum_quantity': minimum,
          'maximum_quantity': maximum,
          'expiry_warning_days': days,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await session.audit(txn, 'STOCK_THRESHOLDS_CHANGED', 'product', product,
          details: {'location': location});
    });
  }

  Future<List<Map<String, Object?>>> expiries({String? locationId}) async {
    await session.check('stock.read');
    return _db.rawQuery('''
      SELECT l.*, p.name AS product_name, p.unit, sl.name AS location_name,
        SUM(CASE WHEN m.to_location_id = sl.id THEN m.quantity ELSE 0 END -
            CASE WHEN m.from_location_id = sl.id THEN m.quantity ELSE 0 END) AS quantity
      FROM stock_lots l JOIN products p ON p.id = l.product_id
      JOIN stock_movements m ON m.lot_id = l.id
      JOIN stock_locations sl ON sl.id IN (m.from_location_id, m.to_location_id)
      LEFT JOIN stock_alert_rules r ON r.product_id = l.product_id AND r.location_id = sl.id
      WHERE sl.active = 1 AND date(l.expiry_date) <=
        date('now','localtime','+' || COALESCE(r.expiry_warning_days,30) || ' days')
        AND (? IS NULL OR sl.id = ?)
      GROUP BY l.id, sl.id HAVING quantity > 0 ORDER BY l.expiry_date
    ''', [locationId, locationId]);
  }
}
