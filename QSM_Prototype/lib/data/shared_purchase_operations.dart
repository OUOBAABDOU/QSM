import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import 'mobile_store_protocol.dart';
import 'operation_transaction.dart';
import 'purchase_audit.dart';
import 'purchase_receipt.dart';

const purchaseOrderOperation = 'PURCHASE_ORDER';
const purchaseReceiptOperation = 'PURCHASE_RECEIPT';

const shareablePurchaseOrder = '''
  (o.destination_location_id IS NULL OR EXISTS (
    SELECT 1 FROM stock_locations l WHERE l.id = o.destination_location_id
      AND l.active = 1 AND l.server_id IS NOT NULL
  ))
  AND NOT EXISTS (
    SELECT 1 FROM purchase_order_lines ol JOIN products p ON p.id = ol.product_id
    WHERE ol.purchase_order_id = o.id AND (p.active != 1 OR p.server_id IS NULL)
  )
  AND NOT EXISTS (
    SELECT 1 FROM purchase_receipts r JOIN stock_locations l ON l.id = r.location_id
    WHERE r.purchase_order_id = o.id AND (l.active != 1 OR l.server_id IS NULL)
  )
''';

bool isPurchaseOperation(Object? kind) =>
    kind == purchaseOrderOperation || kind == purchaseReceiptOperation;

Future<String> purchaseCatalogueId(
  Transaction txn,
  String table,
  String id, {
  required bool toLocal,
}) async {
  final input = toLocal ? 'server_id' : 'id';
  final output = toLocal ? 'id' : 'server_id';
  final row = (await txn.query(table,
          columns: [output],
          where: '$input = ? AND active = 1',
          whereArgs: [id]))
      .singleOrNull;
  final matched = row?[output] as String?;
  if (matched == null) {
    throw StateError(table == 'products'
        ? 'Un article de la commande manque dans le catalogue du magasin.'
        : 'Un emplacement de la commande manque dans le magasin.');
  }
  return matched;
}

class SharedPurchaseOperations {
  static Future<MobileRow> orderRequest(
    Transaction txn,
    MobileRow order,
    MobileRow supplier,
    List<MobileRow> lines,
  ) async {
    final destination = order['destination_location_id'] as String?;
    return _request(order['id'], purchaseOrderOperation, order['order_number'], {
      'supplier_code': supplier['code'],
      'supplier_name': supplier['name'],
      'order_date': _utcDate(order['order_date'] as String),
      'destination_location_id': destination == null
          ? null
          : await purchaseCatalogueId(
              txn, 'stock_locations', destination, toLocal: false),
      'expected_date': order['expected_date'],
      'notes': order['notes'],
      'lines': [
        for (final line in lines)
          {
            ...line,
            'product_id': await purchaseCatalogueId(
                txn, 'products', line['product_id'] as String, toLocal: false),
            'quantity_ordered':
                _wireQuantity(line['quantity_ordered'] as double),
          },
      ],
    });
  }

  static Future<MobileRow> receiptRequest(
    Transaction txn,
    PurchaseReceipt receipt, {
    required String id,
    required String reference,
    required String date,
    String? note,
    String? receivedBy,
    Map<String, String>? lineNotes,
  }) async =>
      _request(id, purchaseReceiptOperation, reference, {
        'order_id': receipt.order['id'],
        'received_at': _utcDate(date),
        'location_id': await purchaseCatalogueId(
            txn, 'stock_locations', receipt.locationId, toLocal: false),
        'note': note,
        'received_by': receivedBy,
        'lines': [
          for (final line in receipt.lines)
            {
              'order_line_id': line.orderLineId,
              'quantity': _wireQuantity(line.quantity),
              'note': lineNotes?[line.orderLineId],
            },
        ],
      });

  static MobileRow _request(
      Object? id, String kind, Object? reference, MobileRow document) {
    final request = <String, Object?>{
      'id': id,
      'kind': kind,
      'reference': reference,
      'purchase': document,
      'stock': <MobileRow>[],
      'payments': <MobileRow>[],
    };
    mobileText(request, 'reference', 240);
    if (mobileRows(document['lines'], 500).isEmpty) {
      throw invalidMobileRequest;
    }
    return request;
  }

  static Future<({String orderId, List<MobileRow> stock})> apply(
    Transaction txn,
    String id,
    String kind,
    String reference,
    MobileRow body,
    MobileActor actor,
  ) async {
    try {
      if (kind == purchaseOrderOperation) {
        await _createOrder(txn, id, reference, body, actor.id);
        return (orderId: id, stock: <MobileRow>[]);
      }
      return await _receive(txn, id, reference, body, actor.id);
    } on StateError catch (error) {
      throw MobileStoreError(409, 'PURCHASE_CONFLICT', error.message);
    } on DatabaseException catch (error) {
      if (!error.isUniqueConstraintError()) rethrow;
      throw const MobileStoreError(409, 'PURCHASE_CONFLICT',
          'Cette référence ou cette ligne d’achat appartient déjà à un document.');
    }
  }

  static Future<void> _createOrder(Transaction txn, String id, String reference,
      MobileRow body, String actorId) async {
    final supplierCode = mobileText(body, 'supplier_code', 120);
    final supplierName = mobileText(body, 'supplier_name', 240);
    final supplier = (await txn.query('suppliers',
            where: 'code = ? COLLATE NOCASE', whereArgs: [supplierCode]))
        .singleOrNull;
    final now = utcNow();
    final supplierId = supplier?['id'] as String? ?? const Uuid().v4();
    if (supplier == null) {
      await txn.insert('suppliers', {
        'id': supplierId,
        'code': supplierCode,
        'name': supplierName,
        'created_at': now,
        'updated_at': now,
      });
      await recordPurchaseEvent(txn, 'SUPPLIER', supplierId, 'CREATED',
          details: supplierCode, actorId: actorId);
    } else if (supplier['active'] != 1 ||
        (supplier['name'] as String).trim().toLowerCase() !=
            supplierName.toLowerCase()) {
      throw StateError(
          'Vérifie le fournisseur $supplierCode sur le téléphone hôte.');
    }
    final destination = _optionalText(body, 'destination_location_id', 100);
    await txn.insert('purchase_orders', {
      'id': id,
      'order_number': reference,
      'supplier_id': supplierId,
      'order_date': _documentDate(body, 'order_date'),
      'expected_date': _optionalText(body, 'expected_date', 50),
      'destination_location_id': destination == null
          ? null
          : await purchaseCatalogueId(
              txn, 'stock_locations', destination, toLocal: true),
      'status': 'ORDERED',
      'notes': _optionalText(body, 'notes', 2000),
      'created_at': now,
      'updated_at': now,
    });
    final lines = mobileRows(body['lines'], 500);
    if (lines.isEmpty) throw invalidMobileRequest;
    for (final line in lines) {
      final product = await purchaseCatalogueId(
          txn, 'products', mobileText(line, 'product_id', 100), toLocal: true);
      final quantity = _quantity(line['quantity_ordered']);
      final tax = _number(line['tax_rate']);
      if (tax > 100) throw invalidMobileRequest;
      final enteredUnit = _optionalText(line, 'entered_unit', 100);
      final enteredQuantity =
          enteredUnit == null ? null : _number(line['entered_quantity']);
      final enteredPrice =
          enteredUnit == null ? null : _number(line['entered_unit_price']);
      final factor = enteredUnit == null ? 1.0 : _number(line['stock_factor']);
      if (enteredQuantity != null) {
        final converted = mobileStockQuantity(enteredQuantity * factor);
        if (converted == null ||
            mobileMicros(converted) != mobileMicros(line['quantity_ordered'])) {
          throw invalidMobileRequest;
        }
      }
      final unitCost = enteredPrice == null
          ? _number(line['unit_cost'])
          : enteredPrice / factor;
      if (!unitCost.isFinite || (enteredPrice ?? 0) > 0 && unitCost == 0) {
        throw invalidMobileRequest;
      }
      await txn.insert('purchase_order_lines', {
        'id': mobileText(line, 'id', 64),
        'purchase_order_id': id,
        'product_id': product,
        'quantity_ordered': quantity,
        'quantity_received': 0,
        'unit_cost': unitCost,
        'tax_rate': tax,
        'note': _optionalText(line, 'note', 2000),
        'entered_unit': enteredUnit,
        'entered_quantity': enteredQuantity,
        'entered_unit_price': enteredPrice,
        'stock_factor': factor,
      });
    }
    await recordPurchaseEvent(txn, 'PURCHASE_ORDER', id, 'CREATED',
        details: reference, actorId: actorId);
  }

  static Future<({String orderId, List<MobileRow> stock})> _receive(
    Transaction txn,
    String id,
    String reference,
    MobileRow body,
    String actorId,
  ) async {
    final orderId = mobileText(body, 'order_id', 64);
    final orders = await txn.rawQuery('''
      SELECT o.id FROM purchase_orders o WHERE o.id = ? AND $shareablePurchaseOrder
    ''', [orderId]);
    if (orders.isEmpty) {
      throw StateError(
          'Rapproche la commande, ses articles et ses emplacements sur l’hôte.');
    }
    final serverLocation = mobileText(body, 'location_id', 100);
    final location = await purchaseCatalogueId(
        txn, 'stock_locations', serverLocation, toLocal: true);
    final quantities = <String, double>{};
    final notes = <String, String>{};
    for (final line in mobileRows(body['lines'], 500)) {
      final lineId = mobileText(line, 'order_line_id', 64);
      if (quantities.containsKey(lineId)) throw invalidMobileRequest;
      quantities[lineId] = _quantity(line['quantity']);
      if (_optionalText(line, 'note', 2000) case final String note) {
        notes[lineId] = note;
      }
    }
    if (quantities.isEmpty) throw invalidMobileRequest;
    final receipt = await PurchaseReceipt.prepare(txn,
        orderId: orderId,
        locationId: location,
        quantities: quantities,
        shared: true);
    final posted = await receipt.post(txn,
        id: id,
        reference: reference,
        date: _documentDate(body, 'received_at'),
        postedAt: utcNow(),
        actorId: actorId,
        receivedBy: _optionalText(body, 'received_by', 240),
        note: _optionalText(body, 'note', 2000),
        lineNotes: notes);
    return (
      orderId: orderId,
      stock: [
        for (final line in posted)
          {
            'receipt_line_id': line.id,
            'product_id': await purchaseCatalogueId(
                txn, 'products', line.productId, toLocal: false),
            'location_id': serverLocation,
            'quantity': _wireQuantity(line.quantity),
          },
      ],
    );
  }

  static String _wireQuantity(double quantity) =>
      mobileStockQuantity(quantity) ??
      (throw StateError(
          'La quantité d’achat dépasse les six décimales du magasin.'));

  static double _quantity(Object? raw) {
    final micros = mobileMicros(raw);
    final quantity = micros / 1000000;
    final wire = mobileStockQuantity(quantity);
    if (micros <= 0 || wire == null || mobileMicros(wire) != micros) {
      throw invalidMobileRequest;
    }
    return quantity;
  }

  static double _number(Object? raw) {
    if (raw is! num || !raw.isFinite || raw < 0) throw invalidMobileRequest;
    return raw.toDouble();
  }

  static String? _optionalText(MobileRow row, String key, int limit) {
    final value = row[key];
    if (value == null || value is String && value.trim().isEmpty) return null;
    return mobileText(row, key, limit);
  }

  static String _utcDate(String date) =>
      DateTime.parse(date).toUtc().toIso8601String();

  static String _documentDate(MobileRow row, String key) {
    final date = DateTime.tryParse(mobileText(row, key, 40));
    if (date == null || !date.isUtc) throw invalidMobileRequest;
    return date.toIso8601String();
  }
}
