import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../models/purchase_line_input.dart';
import 'mobile_store_access.dart';
import 'mobile_store_protocol.dart';
import 'mobile_store_scope.dart';
import 'operation_transaction.dart';
import 'product_units_repository.dart';
import 'purchase_audit.dart';
import 'purchase_receipt.dart';
import 'security_repository.dart';
import 'shared_purchase_operations.dart';
import 'store_operation_queue.dart';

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

  Future<List<Map<String, Object?>>> allSuppliers({String? search}) async {
    if (search == null || search.trim().isEmpty) {
      return db.query('suppliers', orderBy: 'active DESC, name COLLATE NOCASE');
    }
    final value = '%${search.trim()}%';
    return db.query(
      'suppliers',
      where: 'name LIKE ? OR code LIKE ? OR phone LIKE ?',
      whereArgs: [value, value, value],
      orderBy: 'active DESC, name COLLATE NOCASE',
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
    String? orderNumber,
    required String supplierId,
    required List<PurchaseLineInput> lines,
    String? expectedDate,
    String? notes,
    String? destinationLocationId,
    QsmSession? actor,
    String? operationKey,
  }) async {
    if (lines.isEmpty) {
      throw ArgumentError('Au moins une ligne de commande est obligatoire.');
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
      final effectiveOrderNumber = orderNumber?.trim().isNotEmpty == true
          ? orderNumber!.trim()
          : await nextOperationNumber(txn,
              prefix: 'ACH', table: 'purchase_orders', column: 'order_number');
      final duplicate = await txn.query(
        'purchase_orders',
        columns: ['id'],
        where: 'order_number = ?',
        whereArgs: [effectiveOrderNumber],
        limit: 1,
      );
      if (duplicate.isNotEmpty) {
        throw StateError('Cette référence de commande existe déjà.');
      }
      final supplier = await txn.query(
        'suppliers',
        columns: ['id', 'code', 'name'],
        where: 'id = ? AND active = 1',
        whereArgs: [supplierId],
        limit: 1,
      );
      if (supplier.isEmpty)
        throw StateError('Fournisseur introuvable ou inactif.');

      final order = <String, Object?>{
        'id': orderId,
        'order_number': effectiveOrderNumber,
        'supplier_id': supplierId,
        'order_date': now,
        'expected_date': expectedDate,
        'destination_location_id': destinationLocationId,
        'status': 'ORDERED',
        'notes': notes,
        'created_at': now,
        'updated_at': now,
      };
      final units = ProductUnitsRepository(txn);
      final orderLines = <MobileRow>[];
      for (final line in lines) {
        final stock = await units.forLine(
          productId: line.productId,
          quantity: line.quantity,
          unitPrice: line.unitCost,
          conversionId: line.conversionId,
        );
        orderLines.add({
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
      final scope = await MobileStoreScope.of(txn);
      if (scope != MobileStoreScope.standalone) {
        final operation = await SharedPurchaseOperations.orderRequest(
            txn, order, supplier.single, orderLines);
        await _share(txn, scope, actor, operation);
        return orderId;
      }
      await txn.insert('purchase_orders', order);
      for (final line in orderLines) {
        await txn.insert('purchase_order_lines', line);
      }
      await recordPurchaseEvent(txn, 'PURCHASE_ORDER', orderId, 'CREATED',
          details: effectiveOrderNumber, actorId: actor?.userId);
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

  Future<({List<MobileRow> submissions, String? issue})> sharedStatus() =>
      db.transaction((txn) async {
        final source =
            (await txn.query('qsm_starting_stock', where: 'singleton = 1'))
                .singleOrNull;
        final error = source?['feed_error'] as String?;
        final submissions = await txn.rawQuery('''
          SELECT o.reference, o.kind, o.state, o.review_reason
          FROM qsm_outgoing_operations o
          WHERE o.store_id = ? AND o.kind IN (?, ?)
            AND (o.state != 'SYNCED' OR o.server_position > ?)
            AND NOT EXISTS (
              SELECT 1 FROM qsm_store_conflicts c WHERE c.store_id = o.store_id
                AND c.operation_id = o.id AND c.direction = 'OUTGOING'
                AND c.decision = 'RESOLVED'
            )
          ORDER BY o.rowid DESC
        ''', [
          source?['store_id'],
          purchaseOrderOperation,
          purchaseReceiptOperation,
          source?['purchases_position'] ?? -1,
        ]);
        return (submissions: submissions, issue: error);
      });

  /// Réceptionne un lot de lignes. Chaque élément de [quantities] associe
  /// l'identifiant de ligne d'achat à la quantité reçue lors de cette réception.
  /// Par défaut les quantités sont exprimées dans l’unité de stock.
  /// Tout est validé et écrit dans une seule transaction SQLite.
  Future<String> receivePurchase({
    required String purchaseOrderId,
    String? receiptNumber,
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
    if (quantities.isEmpty) {
      throw ArgumentError('Indique au moins une quantité réceptionnée.');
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
      final effectiveReceiptNumber = receiptNumber?.trim().isNotEmpty == true
          ? receiptNumber!.trim()
          : await nextOperationNumber(txn,
              prefix: 'REC',
              table: 'purchase_receipts',
              column: 'receipt_number');
      final scope = await MobileStoreScope.of(txn);
      final shared = scope != MobileStoreScope.standalone;
      final receipt = await PurchaseReceipt.prepare(txn,
          orderId: purchaseOrderId,
          locationId: locationId,
          quantities: quantities,
          quantitiesInOrderUnits: quantitiesInOrderUnits,
          shared: shared);
      if (shared) {
        if (scope == MobileStoreScope.guest &&
            receipt.order['shared_store_id'] == null) {
          throw StateError(
              'Retrouve la commande sur le téléphone hôte avant de la réceptionner.');
        }
        if (lotIds.isNotEmpty) {
          throw StateError(
              'Les réceptions partagées utilisent le stock par article et emplacement.');
        }
        final operation = await SharedPurchaseOperations.receiptRequest(
          txn,
          receipt,
          id: receiptId,
          reference: effectiveReceiptNumber,
          date: now,
          note: note,
          receivedBy: receivedBy,
          lineNotes: lineNotes,
        );
        await _share(txn, scope, actor, operation);
        return receiptId;
      }
      await receipt.post(txn,
          id: receiptId,
          reference: effectiveReceiptNumber,
          date: now,
          note: note,
          receivedBy: receivedBy,
          actorId: actor?.userId,
          lineNotes: lineNotes,
          lotIds: lotIds);
      await actor?.audit(txn, 'GOODS_RECEIVED', 'purchase_receipt', receiptId);
      await StoreOperationQueue.recordReceipt(txn,
          id: receiptId,
          reference: effectiveReceiptNumber,
          fromPurchase: true,
          actorId: actor?.userId ?? receivedBy);
      return receiptId;
    });
  }

  Future<void> _share(Transaction txn, MobileStoreScope scope,
      QsmSession? actor, MobileRow operation) async {
    if (actor == null) {
      throw StateError('Connecte-toi à QSM pour partager cet achat.');
    }
    if (scope == MobileStoreScope.host) {
      await MobileStoreAccess.postPurchase(txn, actor, operation);
    } else {
      await StoreOperationQueue.recordPurchase(txn, operation, actor.userId);
    }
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

  Future<List<MobileRow>> receiptDetails(String orderId) => db.rawQuery('''
    SELECT rl.receipt_id, rl.quantity, p.sku, p.unit
    FROM purchase_receipt_lines rl
    JOIN purchase_receipts r ON r.id = rl.receipt_id
    JOIN products p ON p.id = rl.product_id
    WHERE r.purchase_order_id = ? ORDER BY p.sku
  ''', [orderId]);
}
