import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import 'mobile_store_protocol.dart';
import 'purchase_audit.dart';
import 'stock_ledger.dart';

typedef PurchaseReceiptLine = ({
  String orderLineId,
  String productId,
  double quantity,
  double received,
});

typedef PostedReceiptLine = ({
  String id,
  String productId,
  double quantity,
});

class PurchaseReceipt {
  PurchaseReceipt._(this.order, this.locationId, this.lines);

  final Map<String, Object?> order;
  final String locationId;
  final List<PurchaseReceiptLine> lines;

  static Future<PurchaseReceipt> prepare(
    Transaction txn, {
    required String orderId,
    required String locationId,
    required Map<String, double> quantities,
    bool quantitiesInOrderUnits = false,
    bool shared = false,
  }) async {
    final order = (await txn.query('purchase_orders',
            where: 'id = ?', whereArgs: [orderId]))
        .singleOrNull;
    if (order == null) throw StateError('Commande introuvable.');
    if (!{'ORDERED', 'PARTIALLY_RECEIVED'}.contains(order['status'])) {
      throw StateError('Cette commande ne peut pas être réceptionnée.');
    }
    await StockLedger.requireLocation(txn, locationId);
    final orderLines = {
      for (final row in await txn.query('purchase_order_lines',
          where: 'purchase_order_id = ?', whereArgs: [orderId]))
        row['id']: row,
    };
    final lines = <PurchaseReceiptLine>[];
    for (final entry in quantities.entries) {
      final line = orderLines[entry.key];
      if (line == null) throw StateError('Ligne de commande invalide.');
      final ordered = (line['quantity_ordered'] as num).toDouble();
      final previous = (line['quantity_received'] as num).toDouble();
      final requested = quantitiesInOrderUnits
          ? entry.value * ((line['stock_factor'] as num?) ?? 1)
          : entry.value;
      if (!requested.isFinite || requested <= 0) {
        throw ArgumentError('La quantité reçue convertie est invalide.');
      }
      final (quantity, received) = shared
          ? _sharedAmounts(ordered, previous, requested)
          : _localAmounts(ordered, previous, requested);
      lines.add((
        orderLineId: entry.key,
        productId: line['product_id'] as String,
        quantity: quantity,
        received: received,
      ));
    }
    return PurchaseReceipt._(order, locationId, lines);
  }

  static (double, double) _localAmounts(
      double ordered, double previous, double requested) {
    final remaining = ordered - previous;
    final completes = (requested - remaining).abs() <= remaining * 1e-12;
    if (remaining <= 0 || (requested > remaining && !completes)) {
      throw StateError('La quantité reçue dépasse le reliquat de la commande.');
    }
    return completes ? (remaining, ordered) : (requested, previous + requested);
  }

  static (double, double) _sharedAmounts(
      double ordered, double previous, double requested) {
    final orderedMicros = _micros(ordered);
    final previousMicros = _micros(previous);
    final requestedMicros = _micros(requested);
    final remainingMicros = orderedMicros - previousMicros;
    if (requestedMicros > remainingMicros) {
      throw StateError(
          'La quantité saisie (${mobileQuantity(requestedMicros)}) dépasse '
          'le reliquat (${mobileQuantity(remainingMicros)}) en unités de stock.');
    }
    final receivedMicros = previousMicros + requestedMicros;
    final quantity = requestedMicros / 1000000;
    final received = receivedMicros / 1000000;
    if (_micros(received) != receivedMicros) {
      throw StateError('Le cumul reçu dépasse la précision du magasin.');
    }
    return (quantity, received);
  }

  static int _micros(double quantity) {
    if (quantity == 0) return 0;
    final wire = mobileStockQuantity(quantity);
    if (wire == null) {
      throw StateError(
          'Une quantité de cette commande dépasse les six décimales du magasin.');
    }
    return mobileMicros(wire);
  }

  Future<List<PostedReceiptLine>> post(
    Transaction txn, {
    required String id,
    required String reference,
    required String date,
    String? postedAt,
    String? note,
    String? receivedBy,
    String? actorId,
    Map<String, String>? lineNotes,
    Map<String, String> lotIds = const {},
  }) async {
    final orderId = order['id'] as String;
    await txn.insert('purchase_receipts', {
      'id': id,
      'receipt_number': reference,
      'purchase_order_id': orderId,
      'location_id': locationId,
      'received_at': date,
      'received_by': receivedBy,
      'note': note,
      'created_at': postedAt ?? date,
    });
    final posted = <PostedReceiptLine>[];
    for (final line in lines) {
      final lineId = const Uuid().v4();
      final movementId = await StockLedger.deposit(txn,
          productId: line.productId,
          locationId: locationId,
          portion: StockPortion(line.quantity, lotId: lotIds[line.orderLineId]),
          movement: 'RECEIPT',
          reference: reference,
          note: "Réception commande ${order['order_number']}",
          lineId: lineId);
      await txn.insert('purchase_receipt_lines', {
        'id': lineId,
        'receipt_id': id,
        'purchase_order_line_id': line.orderLineId,
        'product_id': line.productId,
        'quantity': line.quantity,
        'stock_movement_id': movementId,
        'note': lineNotes?[line.orderLineId],
      });
      await txn.update(
          'purchase_order_lines', {'quantity_received': line.received},
          where: 'id = ?', whereArgs: [line.orderLineId]);
      posted.add((id: lineId, productId: line.productId, quantity: line.quantity));
    }
    final pending = await txn.query('purchase_order_lines',
        columns: ['id'],
        where: 'purchase_order_id = ? AND quantity_received < quantity_ordered',
        whereArgs: [orderId],
        limit: 1);
    await txn.update(
        'purchase_orders',
        {
          'status': pending.isEmpty ? 'RECEIVED' : 'PARTIALLY_RECEIVED',
          'updated_at': postedAt ?? date,
        },
        where: 'id = ?',
        whereArgs: [orderId]);
    await recordPurchaseEvent(txn, 'GOODS_RECEIPT', id, 'POSTED',
        details: reference, actorId: actorId ?? receivedBy);
    return posted;
  }
}
