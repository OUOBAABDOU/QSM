import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../models/purchase_line_input.dart';
import 'operation_transaction.dart';
import 'product_units_repository.dart';
import 'purchase_audit.dart';
import 'security_repository.dart';
import 'stock_ledger.dart';

class PurchaseRepository {
  final Database db;
  final Uuid _uuid = const Uuid();

  PurchaseRepository(this.db);

  String _id() => _uuid.v4();
  String _now() => DateTime.now().toIso8601String();

  Future<String> createSupplier({
    required String code,
    required String name,
    String? phone,
    String? email,
    String? address,
    String? contactPerson,
    String? taxNumber,
    String? notes,
  }) async {
    if (code.trim().isEmpty || name.trim().isEmpty) {
      throw ArgumentError(
          'Le code et le nom du fournisseur sont obligatoires.');
    }
    final id = _id();
    final now = _now();
    await db.transaction((txn) async {
      await txn.insert('suppliers', {
        'id': id,
        'code': code.trim(),
        'name': name.trim(),
        'phone': phone,
        'email': email,
        'address': address,
        'contact_person': contactPerson,
        'tax_number': taxNumber,
        'notes': notes,
        'created_at': now,
        'updated_at': now,
      });
      await recordPurchaseEvent(txn, 'SUPPLIER', id, 'CREATED',
          details: code.trim());
    });
    return id;
  }

  Future<List<Map<String, Object?>>> suppliers({String? search}) async {
    if (search == null || search.trim().isEmpty) {
      return db.query('suppliers',
          where: 'active = 1', orderBy: 'name COLLATE NOCASE');
    }
    return db.query(
      'suppliers',
      where: 'active = 1 AND (name LIKE ? OR code LIKE ? OR phone LIKE ?)',
      whereArgs: [
        '%${search.trim()}%',
        '%${search.trim()}%',
        '%${search.trim()}%'
      ],
      orderBy: 'name COLLATE NOCASE',
    );
  }

  Future<void> updateSupplier(String id, Map<String, Object?> values) async {
    const allowed = {
      'code',
      'name',
      'phone',
      'email',
      'address',
      'contact_person',
      'tax_number',
      'notes',
      'active'
    };
    final safe = Map<String, Object?>.fromEntries(
      values.entries.where((e) => allowed.contains(e.key)),
    );
    if (safe.isEmpty) return;
    for (final field in ['code', 'name']) {
      if (!safe.containsKey(field)) continue;
      final value = safe[field];
      if (value is! String || value.trim().isEmpty) {
        throw ArgumentError(
            'Le code et le nom du fournisseur sont obligatoires.');
      }
      safe[field] = value.trim();
    }
    safe['updated_at'] = _now();
    await db.transaction((txn) async {
      final updated =
          await txn.update('suppliers', safe, where: 'id = ?', whereArgs: [id]);
      if (updated != 0)
        await recordPurchaseEvent(txn, 'SUPPLIER', id, 'UPDATED');
    });
  }

  Future<String> createPurchaseOrder({
    required String orderNumber,
    required String supplierId,
    required List<PurchaseLineInput> lines,
    String? expectedDate,
    String? notes,
    String? destinationLocationId,
    QsmSession? actor,
    String? operationKey,
  }) async {
    if (orderNumber.trim().isEmpty || lines.isEmpty) {
      throw ArgumentError(
          'La référence et au moins une ligne sont obligatoires.');
    }
    if (lines.map((line) => line.productId).toSet().length != lines.length) {
      throw ArgumentError('Chaque produit doit figurer sur une seule ligne.');
    }
    for (final line in lines) {
      if (!line.quantity.isFinite ||
          line.quantity <= 0 ||
          !line.unitCost.isFinite ||
          line.unitCost < 0 ||
          !line.taxRate.isFinite ||
          line.taxRate < 0 ||
          line.taxRate > 100) {
        throw ArgumentError(
            'Quantité, coût unitaire ou taux de taxe invalide.');
      }
    }

    final orderId = _id();
    final now = _now();
    return _write('purchase.order', operationKey, actor, [
      orderNumber,
      supplierId,
      expectedDate,
      notes,
      destinationLocationId,
      lines
          .map((line) => [
                line.productId,
                line.quantity,
                line.unitCost,
                line.taxRate,
                line.note,
                if (line.conversionId != null) line.conversionId,
              ])
          .toList()
    ], (txn) async {
      final supplier = await txn.query(
        'suppliers',
        columns: ['id'],
        where: 'id = ? AND active = 1',
        whereArgs: [supplierId],
        limit: 1,
      );
      if (supplier.isEmpty)
        throw StateError('Fournisseur introuvable ou inactif.');

      await txn.insert('purchase_orders', {
        'id': orderId,
        'order_number': orderNumber.trim(),
        'supplier_id': supplierId,
        'order_date': now,
        'expected_date': expectedDate,
        'destination_location_id': destinationLocationId,
        'status': 'ORDERED',
        'notes': notes,
        'created_at': now,
        'updated_at': now,
      });
      final units = ProductUnitsRepository(txn);
      for (final line in lines) {
        final stock = await units.forLine(
          productId: line.productId,
          quantity: line.quantity,
          unitPrice: line.unitCost,
          conversionId: line.conversionId,
        );
        await txn.insert('purchase_order_lines', {
          'id': _id(),
          'purchase_order_id': orderId,
          'product_id': line.productId,
          'quantity_ordered': stock.quantity,
          'quantity_received': 0,
          'unit_cost': stock.unitPrice,
          'tax_rate': line.taxRate,
          'note': line.note,
          ...stock.snapshot,
        });
      }
      await recordPurchaseEvent(txn, 'PURCHASE_ORDER', orderId, 'CREATED',
          details: orderNumber.trim(), actorId: actor?.userId);
      await actor?.audit(
          txn, 'PURCHASE_ORDER_CREATED', 'purchase_order', orderId);
      return orderId;
    });
  }

  Future<List<Map<String, Object?>>> purchaseOrders({String? status}) async {
    return db.rawQuery('''
      SELECT po.*, s.name AS supplier_name,
        (SELECT COUNT(*) FROM purchase_order_lines pol
         WHERE pol.purchase_order_id = po.id) AS line_count
      FROM purchase_orders po
      JOIN suppliers s ON s.id = po.supplier_id
      ${status == null ? '' : 'WHERE po.status = ?'}
      ORDER BY po.order_date DESC
    ''', status == null ? [] : [status]);
  }

  Future<List<Map<String, Object?>>> orderDetails(String orderId) async {
    return db.rawQuery('''
      SELECT pol.*, p.sku, p.name AS product_name, p.unit
      FROM purchase_order_lines pol
      JOIN products p ON p.id = pol.product_id
      WHERE pol.purchase_order_id = ?
      ORDER BY p.name
    ''', [orderId]);
  }

  /// Réceptionne un lot de lignes. Chaque élément de [quantities] associe
  /// l'identifiant de ligne d'achat à la quantité reçue lors de cette réception.
  /// Par défaut les quantités sont exprimées dans l’unité de stock.
  /// Tout est validé et écrit dans une seule transaction SQLite.
  Future<String> receivePurchase({
    required String purchaseOrderId,
    required String receiptNumber,
    required String locationId,
    required Map<String, double> quantities,
    bool quantitiesInOrderUnits = false,
    String? note,
    String? receivedBy,
    Map<String, String>? lineNotes,
    Map<String, String> lotIds = const {},
    QsmSession? actor,
    String? operationKey,
  }) async {
    if (receiptNumber.trim().isEmpty || quantities.isEmpty) {
      throw ArgumentError('Référence de réception et quantités obligatoires.');
    }
    if (quantities.values.any((q) => !q.isFinite || q <= 0)) {
      throw ArgumentError(
          'Chaque quantité réceptionnée doit être positive et finie.');
    }

    final receiptId = _id();
    final now = _now();

    return _write('purchase.receipt', operationKey, actor, [
      purchaseOrderId,
      receiptNumber,
      locationId,
      quantities,
      note,
      receivedBy,
      lineNotes,
      lotIds,
      if (quantitiesInOrderUnits) true,
    ], (txn) async {
      final orderRows = await txn.query(
        'purchase_orders',
        where: 'id = ?',
        whereArgs: [purchaseOrderId],
        limit: 1,
      );
      if (orderRows.isEmpty) throw StateError('Commande introuvable.');
      final status = orderRows.first['status'] as String;
      if (status == 'CANCELLED' || status == 'DRAFT' || status == 'RECEIVED') {
        throw StateError('Cette commande ne peut pas être réceptionnée.');
      }

      final location = await txn.query(
        'stock_locations',
        columns: ['id'],
        where: 'id = ? AND active = 1',
        whereArgs: [locationId],
        limit: 1,
      );
      if (location.isEmpty)
        throw StateError('Emplacement de stock introuvable ou inactif.');

      await txn.insert('purchase_receipts', {
        'id': receiptId,
        'receipt_number': receiptNumber.trim(),
        'purchase_order_id': purchaseOrderId,
        'location_id': locationId,
        'received_at': now,
        'received_by': receivedBy,
        'note': note,
        'created_at': now,
      });

      for (final entry in quantities.entries) {
        final rows = await txn.query(
          'purchase_order_lines',
          where: 'id = ? AND purchase_order_id = ?',
          whereArgs: [entry.key, purchaseOrderId],
          limit: 1,
        );
        if (rows.isEmpty)
          throw StateError('Ligne de commande invalide: ${entry.key}');
        final line = rows.first;
        final ordered = (line['quantity_ordered'] as num).toDouble();
        final alreadyReceived = (line['quantity_received'] as num).toDouble();
        final remaining = ordered - alreadyReceived;
        final requested = quantitiesInOrderUnits
            ? entry.value * ((line['stock_factor'] as num?) ?? 1)
            : entry.value;
        if (!requested.isFinite || requested <= 0) {
          throw ArgumentError('La quantité reçue convertie est invalide.');
        }
        // Absorb rounding of decimal inputs without recording surplus stock.
        final completesLine =
            (requested - remaining).abs() <= remaining * 1e-12;
        if (remaining <= 0 || (requested > remaining && !completesLine)) {
          throw StateError(
              'La quantité reçue dépasse le reliquat de la commande.');
        }
        final quantity = completesLine ? remaining : requested;
        final movementId = await StockLedger.deposit(txn,
            productId: line['product_id'] as String,
            locationId: locationId,
            portion: StockPortion(quantity, lotId: lotIds[entry.key]),
            movement: 'RECEIPT',
            reference: receiptNumber.trim(),
            note: 'Réception commande ${orderRows.first['order_number']}');
        await txn.insert('purchase_receipt_lines', {
          'id': _id(),
          'receipt_id': receiptId,
          'purchase_order_line_id': entry.key,
          'product_id': line['product_id'],
          'quantity': quantity,
          'stock_movement_id': movementId,
          'note': lineNotes?[entry.key],
        });
        await txn.update(
          'purchase_order_lines',
          {
            'quantity_received':
                completesLine ? ordered : alreadyReceived + quantity
          },
          where: 'id = ?',
          whereArgs: [entry.key],
        );
      }

      final remainingLines = await txn.query(
        'purchase_order_lines',
        columns: ['id'],
        where: 'purchase_order_id = ? AND quantity_received < quantity_ordered',
        whereArgs: [purchaseOrderId],
        limit: 1,
      );
      final newStatus =
          remainingLines.isEmpty ? 'RECEIVED' : 'PARTIALLY_RECEIVED';
      await txn.update(
        'purchase_orders',
        {'status': newStatus, 'updated_at': now},
        where: 'id = ?',
        whereArgs: [purchaseOrderId],
      );
      await recordPurchaseEvent(txn, 'GOODS_RECEIPT', receiptId, 'POSTED',
          details: receiptNumber.trim(), actorId: actor?.userId ?? receivedBy);
      await actor?.audit(txn, 'GOODS_RECEIVED', 'purchase_receipt', receiptId);
      return receiptId;
    });
  }

  Future<String> _write(String scope, String? key, QsmSession? actor,
          Object payload, Future<String> Function(Transaction) write) =>
      db.transaction((txn) async {
        await actor?.check('purchases.manage', executor: txn);
        return key == null
            ? write(txn)
            : once(txn, scope, key, payload, actor?.userId, () => write(txn));
      });

  Future<List<Map<String, Object?>>> receiptHistory(
      {String? purchaseOrderId}) async {
    return db.rawQuery('''
      SELECT pr.*, sl.name AS location_name
      FROM purchase_receipts pr
      JOIN stock_locations sl ON sl.id = pr.location_id
      WHERE (? IS NULL OR pr.purchase_order_id = ?)
      ORDER BY pr.received_at DESC
    ''', [purchaseOrderId, purchaseOrderId]);
  }
}
