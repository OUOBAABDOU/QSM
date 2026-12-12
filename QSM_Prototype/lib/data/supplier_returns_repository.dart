import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import 'mobile_store_scope.dart';
import 'money.dart';
import 'operation_transaction.dart';
import 'security_repository.dart';
import 'stock_ledger.dart';

class SupplierReturnsRepository {
  SupplierReturnsRepository(this.session);
  final QsmSession session;
  Database get _db => session.repository.db;

  Future<List<Map<String, Object?>>> history() async {
    await session.check('purchases.manage');
    return _db.rawQuery('''
      SELECT r.*, p.name AS product_name, p.unit, pr.receipt_number, s.name AS supplier_name
      FROM purchase_returns r JOIN purchase_receipt_lines rl ON rl.id = r.receipt_line_id
      JOIN products p ON p.id = rl.product_id JOIN purchase_receipts pr ON pr.id = rl.receipt_id
      JOIN purchase_orders po ON po.id = pr.purchase_order_id JOIN suppliers s ON s.id = po.supplier_id
      ORDER BY r.created_at DESC
    ''');
  }

  Future<List<Map<String, Object?>>> eligible() async {
    await session.check('purchases.manage');
    return (await _lines(_db))
        .where((line) => (line['remaining'] as num) > 0)
        .toList();
  }

  Future<List<Map<String, Object?>>> _lines(DatabaseExecutor db,
          {String? id}) =>
      db.rawQuery('''
    SELECT rl.*, pr.receipt_number, pr.location_id, p.name AS product_name, p.unit, s.name AS supplier_name,
      pl.unit_cost, pl.entered_unit_price, pl.stock_factor, pl.tax_rate,
      m.lot_id, m.serial_id,
      rl.quantity - COALESCE((SELECT SUM(r.quantity) FROM purchase_returns r
        WHERE r.receipt_line_id = rl.id),0) AS remaining,
      COALESCE((SELECT SUM(r.credit_minor) FROM purchase_returns r WHERE r.receipt_line_id = rl.id),0) AS credited
    FROM purchase_receipt_lines rl JOIN products p ON p.id = rl.product_id
    JOIN purchase_receipts pr ON pr.id = rl.receipt_id
    JOIN purchase_order_lines pl ON pl.id = rl.purchase_order_line_id
    JOIN purchase_orders po ON po.id = pr.purchase_order_id JOIN suppliers s ON s.id = po.supplier_id
    LEFT JOIN stock_movements m ON m.id = rl.stock_movement_id
    WHERE (? IS NULL OR rl.id = ?) ORDER BY pr.received_at DESC
  ''', [id, id]);

  Future<String> post(String number, String lineId, double quantity,
          String reason, String key) =>
      _db.transaction((txn) async {
        await session.check('purchases.manage', executor: txn);
        await MobileStoreScope.requireStandaloneStock(txn, 'Le retour fournisseur');
        return once(txn, 'supplier.return', key,
            [number, lineId, quantity, reason], session.userId, () async {
          if (number.trim().isEmpty ||
              reason.trim().isEmpty ||
              quantity <= 0 ||
              !quantity.isFinite) {
            throw ArgumentError(
                'Numéro, quantité et motif de retour obligatoires.');
          }
          final lines = await _lines(txn, id: lineId);
          if (lines.isEmpty)
            throw StateError('Ligne de réception introuvable.');
          final line = lines.single;
          final remaining = (line['remaining'] as num).toDouble();
          if (remaining <= 0 || quantity - remaining > remaining * 1e-12) {
            throw StateError('Le retour dépasse la quantité reçue.');
          }
          final posted = quantity > remaining ? remaining : quantity;
          final originalQuantity = (line['quantity'] as num).toDouble();
          final price =
              ((line['entered_unit_price'] ?? line['unit_cost']) as num) *
                  (1 + (line['tax_rate'] as num) / 100);
          final returned = (originalQuantity - remaining + posted) /
              ((line['stock_factor'] as num?) ?? 1);
          final credit =
              amountInMinorUnits(returned * price) - (line['credited'] as int);
          final origin = line['location_id'] as String;
          await StockLedger.withdraw(txn,
              productId: line['product_id'] as String,
              locationId: origin,
              quantity: posted,
              movement: 'ISSUE',
              reference: number.trim(),
              note: 'Retour fournisseur · $reason',
              selectLot: line['lot_id'] != null,
              lotId: line['lot_id'] as String?,
              selectSerial: line['serial_id'] != null,
              serialId: line['serial_id'] as String?);
          final id = const Uuid().v4();
          await txn.insert('purchase_returns', {
            'id': id,
            'number': number.trim(),
            'receipt_line_id': lineId,
            'location_id': origin,
            'quantity': posted,
            'credit_minor': credit,
            'reason': reason.trim(),
            'created_by': session.userId,
            'created_at': utcNow()
          });
          await session.audit(
              txn, 'SUPPLIER_RETURN_POSTED', 'purchase_return', id);
          return id;
        });
      });
}
