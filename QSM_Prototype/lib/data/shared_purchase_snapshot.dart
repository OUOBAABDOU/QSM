import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import 'mobile_store_protocol.dart';
import 'operation_transaction.dart';
import 'shared_purchase_operations.dart';

class SharedPurchaseSnapshot {
  static Future<MobileRow> read(Transaction txn, int through, int? after) async {
    final position = (await txn.rawQuery('''
      SELECT COALESCE(MAX(store_position), 0) AS position FROM purchase_orders
    ''')).single['position'] as int;
    if (after != null && after > position) {
      throw const MobileStoreError(409, 'STORE_CURSOR_CHANGED',
          'Le journal des achats de l’hôte a reculé. Vérifie la sauvegarde.');
    }
    if (position > through || position == after) return {'position': position};
    final orders = await txn.rawQuery('''
      SELECT o.id, o.order_number, o.order_date, o.expected_date, o.status,
        o.notes, o.created_at, o.updated_at, o.store_position,
        s.code AS supplier_code, s.name AS supplier_name,
        l.server_id AS destination_location_id
      FROM purchase_orders o JOIN suppliers s ON s.id = o.supplier_id
      LEFT JOIN stock_locations l ON l.id = o.destination_location_id
      WHERE (? IS NULL OR o.store_position > ?) AND $shareablePurchaseOrder
      ORDER BY o.order_date, o.id
    ''', [after, after]);
    return {
      'position': position,
      'orders': [
        for (final order in orders)
          {
            ...order,
            'lines': await txn.rawQuery('''
              SELECT ol.id, p.server_id AS product_id, ol.quantity_ordered,
                ol.quantity_received, ol.unit_cost, ol.tax_rate, ol.note,
                ol.entered_unit, ol.entered_quantity, ol.entered_unit_price, ol.stock_factor
              FROM purchase_order_lines ol JOIN products p ON p.id = ol.product_id
              WHERE ol.purchase_order_id = ? ORDER BY ol.rowid
            ''', [order['id']]),
            'receipts': await _receipts(txn, order['id'] as String),
          },
      ],
    };
  }

  static Future<List<MobileRow>> _receipts(Transaction txn, String orderId) async {
    final receipts = await txn.rawQuery('''
      SELECT r.id, r.receipt_number, l.server_id AS location_id,
        r.received_at, r.received_by, r.note, r.created_at
      FROM purchase_receipts r JOIN stock_locations l ON l.id = r.location_id
      WHERE r.purchase_order_id = ? ORDER BY r.rowid
    ''', [orderId]);
    return [
      for (final receipt in receipts)
        {
          ...receipt,
          'lines': await txn.query('purchase_receipt_lines',
              columns: ['id', 'purchase_order_line_id', 'quantity', 'note'],
              where: 'receipt_id = ?',
              whereArgs: [receipt['id']],
              orderBy: 'rowid'),
        },
    ];
  }

  static Future<void> apply(
      Transaction txn, String storeId, List<MobileRow> orders) async {
    try {
      for (final order in orders) {
        await _applyOrder(txn, storeId, order);
      }
    } on DatabaseException catch (error) {
      if (!error.isUniqueConstraintError()) rethrow;
      throw StateError(
          'Une référence de commande ou de réception existe déjà dans les achats locaux. Un rapprochement est nécessaire.');
    }
  }

  static Future<void> _applyOrder(
      Transaction txn, String storeId, MobileRow order) async {
    final orderId = mobileText(order, 'id', 64);
    final destination = order['destination_location_id'] as String?;
    await _upsert(
      txn,
      'purchase_orders',
      {
        for (final key in [
          'id',
          'order_number',
          'order_date',
          'expected_date',
          'status',
          'notes',
          'created_at',
          'updated_at',
          'store_position',
        ])
          key: order[key],
        'shared_store_id': storeId,
        'supplier_id': await _supplier(txn, order),
        'destination_location_id': destination == null
            ? null
            : await purchaseCatalogueId(
                txn, 'stock_locations', destination, toLocal: true),
      },
      'shared_store_id',
    );

    final products = <String, String>{};
    for (final line in (order['lines'] as List).map(mobileObject)) {
      final lineId = mobileText(line, 'id', 64);
      final product = await purchaseCatalogueId(
          txn, 'products', mobileText(line, 'product_id', 100), toLocal: true);
      products[lineId] = product;
      await _upsert(
        txn,
        'purchase_order_lines',
        {
          for (final key in [
            'id',
            'quantity_ordered',
            'quantity_received',
            'unit_cost',
            'tax_rate',
            'note',
            'entered_unit',
            'entered_quantity',
            'entered_unit_price',
            'stock_factor',
          ])
            key: line[key],
          'purchase_order_id': orderId,
          'product_id': product,
        },
        'purchase_order_id',
      );
    }
    for (final receipt in (order['receipts'] as List).map(mobileObject)) {
      await _applyReceipt(txn, orderId, receipt, products);
    }
  }

  static Future<void> _applyReceipt(Transaction txn, String orderId,
      MobileRow receipt, Map<String, String> products) async {
    final receiptId = mobileText(receipt, 'id', 64);
    await _upsert(
      txn,
      'purchase_receipts',
      {
        for (final key in [
          'id',
          'receipt_number',
          'received_at',
          'received_by',
          'note',
          'created_at',
        ])
          key: receipt[key],
        'purchase_order_id': orderId,
        'location_id': await purchaseCatalogueId(
            txn, 'stock_locations', mobileText(receipt, 'location_id', 100),
            toLocal: true),
      },
      'purchase_order_id',
    );
    for (final line in (receipt['lines'] as List).map(mobileObject)) {
      final lineId = mobileText(line, 'id', 64);
      final product = products[line['purchase_order_line_id']];
      if (product == null) {
        throw StateError('Un bon de réception comporte une ligne inconnue.');
      }
      // Opening balances already include earlier receipts.
      final movement = (await txn.query('stock_movements',
              columns: ['id'],
              where: "source_line_id = ? AND movement_type = 'RECEIPT'",
              whereArgs: [lineId],
              limit: 1))
          .singleOrNull;
      await _upsert(
        txn,
        'purchase_receipt_lines',
        {
          'id': lineId,
          'receipt_id': receiptId,
          'purchase_order_line_id': line['purchase_order_line_id'],
          'product_id': product,
          'quantity': line['quantity'],
          'note': line['note'],
          'stock_movement_id': movement?['id'],
        },
        'receipt_id',
      );
    }
  }

  static Future<String> _supplier(Transaction txn, MobileRow order) async {
    final code = order['supplier_code'] as String;
    final matches = await txn.query('suppliers',
        columns: ['id'], where: 'code = ? COLLATE NOCASE', whereArgs: [code]);
    if (matches.isNotEmpty) return matches.single['id'] as String;
    final id = const Uuid().v4();
    final now = utcNow();
    await txn.insert('suppliers', {
      'id': id,
      'code': code,
      'name': order['supplier_name'],
      'created_at': now,
      'updated_at': now,
    });
    return id;
  }

  static Future<void> _upsert(
      Transaction txn, String table, MobileRow row, String parent) async {
    final updated = await txn.update(table, row,
        where: 'id = ? AND $parent = ?', whereArgs: [row['id'], row[parent]]);
    if (updated == 0) await txn.insert(table, row);
  }
}
