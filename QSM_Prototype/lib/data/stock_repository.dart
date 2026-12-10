import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';
import 'app_database.dart';
import '../models/stock_movement.dart';
import 'stock_ledger.dart';

class StockRepository {
  final _uuid = const Uuid();
  Database get _db => AppDatabase.instance.db;

  Future<List<Map<String, Object?>>> locations() =>
      _db.query('stock_locations', where: 'active = 1', orderBy: 'name');

  Future<List<Map<String, Object?>>> products() => _db.query('products',
      columns: ['id', 'sku', 'name', 'unit', 'min_stock'],
      where: 'active = 1',
      orderBy: 'name');

  Future<double> balance(String productId, String locationId) =>
      balanceIn(_db, productId, locationId);

  Future<List<Map<String, Object?>>> balances() async => _db.rawQuery('''
    WITH reserved AS (
      SELECT product_id, location_id, SUM(quantity) AS quantity
      FROM sale_reserved_stock GROUP BY product_id, location_id
    ), balances AS (
      SELECT p.id AS product_id, p.sku, p.name, p.unit,
        COALESCE(r.minimum_quantity, p.min_stock) AS min_stock, r.maximum_quantity AS max_stock,
        l.id AS location_id, l.name AS location_name,
        COALESCE(SUM(CASE WHEN m.to_location_id = l.id THEN m.quantity ELSE 0 END -
                     CASE WHEN m.from_location_id = l.id THEN m.quantity ELSE 0 END), 0) AS quantity,
        COALESCE(s.quantity, 0) AS reserved_quantity
      FROM products p CROSS JOIN stock_locations l
      LEFT JOIN stock_movements m ON m.product_id = p.id
        AND (m.from_location_id = l.id OR m.to_location_id = l.id)
      LEFT JOIN stock_alert_rules r ON r.product_id = p.id AND r.location_id = l.id
      LEFT JOIN reserved s ON s.product_id = p.id AND s.location_id = l.id
      WHERE p.active = 1 AND l.active = 1
      GROUP BY p.id, l.id
    )
    SELECT *, MAX(0, quantity - reserved_quantity) AS available_quantity
    FROM balances ORDER BY name, location_name
  ''');

  Future<void> receive(
      {required String productId,
      required String locationId,
      required double quantity,
      String? reference,
      String? note}) async {
    _validateQuantity(quantity);
    await _insert(
        productId: productId,
        type: 'RECEIPT',
        quantity: quantity,
        toLocationId: locationId,
        reference: reference,
        note: note);
  }

  Future<void> issue(
      {required String productId,
      required String locationId,
      required double quantity,
      String? reference,
      String? note}) async {
    _validateQuantity(quantity);
    await _db.transaction((txn) async {
      await StockLedger.withdraw(txn,
          productId: productId,
          locationId: locationId,
          quantity: quantity,
          movement: 'ISSUE',
          reference: reference,
          note: note);
    });
  }

  Future<void> transfer(
      {required String productId,
      required String fromLocationId,
      required String toLocationId,
      required double quantity,
      String? reference,
      String? note}) async {
    if (fromLocationId == toLocationId)
      throw ArgumentError('Choisir deux emplacements différents.');
    _validateQuantity(quantity);
    await _db.transaction((txn) async {
      final portions = await StockLedger.withdraw(txn,
          productId: productId,
          locationId: fromLocationId,
          quantity: quantity,
          movement: 'TRANSFER_OUT',
          reference: reference,
          note: note,
          serialStatus: 'IN_TRANSIT');
      for (final portion in portions) {
        await StockLedger.deposit(txn,
            productId: productId,
            locationId: toLocationId,
            portion: portion,
            movement: 'TRANSFER_IN',
            reference: reference,
            note: note);
      }
    });
  }

  void _validateQuantity(double quantity) {
    if (!quantity.isFinite || quantity <= 0) {
      throw ArgumentError('La quantité doit être un nombre positif et fini.');
    }
  }

  static Future<double> balanceIn(
      DatabaseExecutor db, String productId, String locationId) async {
    final rows = await db.rawQuery('''
      SELECT COALESCE(SUM(
        CASE WHEN to_location_id = ? THEN quantity ELSE 0 END -
        CASE WHEN from_location_id = ? THEN quantity ELSE 0 END
      ),0) AS balance FROM stock_movements WHERE product_id = ?
    ''', [locationId, locationId, productId]);
    return (rows.first['balance'] as num).toDouble();
  }

  Future<void> _insert(
      {required String productId,
      required String type,
      required double quantity,
      String? fromLocationId,
      String? toLocationId,
      String? reference,
      String? note}) async {
    await _db.insert(
        'stock_movements',
        {
          'id': _uuid.v4(),
          'product_id': productId,
          'movement_type': type,
          'quantity': quantity,
          'from_location_id': fromLocationId,
          'to_location_id': toLocationId,
          'reference': reference,
          'note': note,
          'created_at': DateTime.now().toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.abort);
  }

  Future<List<StockMovement>> history(
      {String? productId, String? locationId}) async {
    final rows = await _db.rawQuery('''
      SELECT m.*, p.name AS product_name, p.sku,
        src.name AS from_name, dst.name AS to_name
      FROM stock_movements m JOIN products p ON p.id = m.product_id
      LEFT JOIN stock_locations src ON src.id = m.from_location_id
      LEFT JOIN stock_locations dst ON dst.id = m.to_location_id
      WHERE (? IS NULL OR m.product_id = ?)
        AND (? IS NULL OR m.from_location_id = ? OR m.to_location_id = ?)
      ORDER BY m.created_at DESC, m.rowid DESC
    ''', [productId, productId, locationId, locationId, locationId]);
    return rows.map(StockMovement.fromMap).toList();
  }
}
