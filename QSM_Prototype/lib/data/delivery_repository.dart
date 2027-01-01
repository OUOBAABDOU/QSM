import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../models/delivery_line_input.dart';
import 'store_operation_queue.dart';

class DeliveryRepository {
  DeliveryRepository(this.db, {Uuid? uuid}) : _uuid = uuid ?? const Uuid();

  final Database db;
  final Uuid _uuid;

  String _now() => DateTime.now().toUtc().toIso8601String();

  static const transitions = {
    'PREPARING': ['IN_TRANSIT', 'CANCELLED'],
    'IN_TRANSIT': ['DELIVERED', 'FAILED', 'CANCELLED'],
    'FAILED': ['PREPARING', 'CANCELLED'],
  };

  Future<List<Map<String, Object?>>> partners() =>
      db.query('delivery_partners', where: 'active = 1', orderBy: 'name');

  Future<List<Map<String, Object?>>> allPartners() =>
      db.query('delivery_partners', orderBy: 'active DESC, name COLLATE NOCASE');

  Future<List<Map<String, Object?>>> availableLines(String saleId) async =>
      (await _availableLines(db, saleId))
          .where((line) => (line['remaining'] as num) > 0)
          .toList();

  Future<List<Map<String, Object?>>> _availableLines(
          DatabaseExecutor executor, String saleId) =>
      executor.rawQuery('''
        SELECT sl.id, sl.quantity, p.sku, p.name AS product_name, p.unit,
          sl.quantity - COALESCE((SELECT SUM(dl.quantity)
            FROM delivery_lines dl JOIN deliveries d ON d.id = dl.delivery_id
            WHERE dl.sale_line_id = sl.id AND d.status NOT IN ('CANCELLED','FAILED')), 0)
            - COALESCE((SELECT SUM(r.quantity) FROM sale_returns r WHERE r.sale_line_id = sl.id),0) AS remaining
        FROM sales_document_lines sl JOIN products p ON p.id = sl.product_id
        WHERE sl.document_id = ? ORDER BY p.name, sl.id
      ''', [saleId]);

  Future<List<Map<String, Object?>>> deliveryLines(String deliveryId) =>
      db.rawQuery('''
    SELECT dl.quantity, p.sku, p.name AS product_name, p.unit
    FROM delivery_lines dl
    JOIN sales_document_lines sl ON sl.id = dl.sale_line_id
    JOIN products p ON p.id = sl.product_id WHERE dl.delivery_id = ?
  ''', [deliveryId]);

  double _reservedQuantity(
      DeliveryLineInput line, Map<String, Map<String, Object?>> source) {
    final original = source[line.saleLineId];
    if (original == null) throw StateError('Ligne de vente non trouvée.');
    final remaining = (original['remaining'] as num).toDouble();
    if (remaining <= 0 || line.quantity - remaining > remaining * 1e-12) {
      throw StateError(
          'La quantité de ${original['sku']} dépasse le reste à livrer.');
    }
    return line.quantity > remaining ? remaining : line.quantity;
  }

  Future<String> createPartner({
    required String type,
    required String name,
    String? phone,
    String? vehicleInfo,
    String? companyName,
    String? notes,
  }) async {
    if (!['INTERNAL_DRIVER', 'EXTERNAL_CARRIER'].contains(type) ||
        name.trim().isEmpty) {
      throw ArgumentError('Type et nom du prestataire sont obligatoires.');
    }
    final id = _uuid.v4();
    final now = _now();
    await db.insert('delivery_partners', {
      'id': id,
      'partner_type': type,
      'name': name.trim(),
      'phone': phone,
      'vehicle_info': vehicleInfo,
      'company_name': companyName,
      'notes': notes,
      'active': 1,
      'created_at': now,
      'updated_at': now,
    });
    return id;
  }

  Future<void> updatePartner({
    required String id,
    required String type,
    required String name,
    String? phone,
    String? vehicleInfo,
    String? companyName,
    String? notes,
  }) async {
    if (!['INTERNAL_DRIVER', 'EXTERNAL_CARRIER'].contains(type) ||
        name.trim().isEmpty) {
      throw ArgumentError('Type et nom du prestataire sont obligatoires.');
    }
    final updated = await db.update(
      'delivery_partners',
      {
        'partner_type': type,
        'name': name.trim(),
        'phone': phone,
        'vehicle_info': vehicleInfo,
        'company_name': companyName,
        'notes': notes,
        'updated_at': _now(),
      },
      where: 'id = ?',
      whereArgs: [id],
    );
    if (updated == 0) throw StateError('Prestataire introuvable.');
  }

  Future<void> setPartnerActive(String id, bool active) async {
    final updated = await db.update(
      'delivery_partners',
      {'active': active ? 1 : 0, 'updated_at': _now()},
      where: 'id = ?',
      whereArgs: [id],
    );
    if (updated == 0) throw StateError('Prestataire introuvable.');
  }

  Future<String> createDelivery({
    required String number,
    required String saleDocumentId,
    required String address,
    required List<DeliveryLineInput> lines,
    String? partnerId,
    String? recipientName,
    String? recipientPhone,
    String? plannedAt,
    String? notes,
    String? createdBy,
  }) async {
    if (number.trim().isEmpty || address.trim().isEmpty || lines.isEmpty) {
      throw ArgumentError(
          'Numéro, adresse et au moins une ligne sont obligatoires.');
    }
    if (lines.any((line) => !line.quantity.isFinite || line.quantity <= 0)) {
      throw ArgumentError('Les quantités livrées doivent être positives.');
    }
    if (lines.map((line) => line.saleLineId).toSet().length != lines.length) {
      throw ArgumentError(
          'Chaque ligne de vente ne peut figurer qu’une fois dans une livraison.');
    }

    final deliveryId = _uuid.v4();
    final now = _now();

    await db.transaction((txn) async {
      final sales = await txn.query(
        'sales_documents',
        columns: ['id', 'document_type', 'status'],
        where: "id = ? AND document_type = 'SALE' AND status = 'VALIDATED'",
        whereArgs: [saleDocumentId],
        limit: 1,
      );
      if (sales.isEmpty) {
        throw StateError('La livraison doit être liée à une vente validée.');
      }

      if (partnerId != null) {
        final partners = await txn.query(
          'delivery_partners',
          columns: ['id'],
          where: 'id = ? AND active = 1',
          whereArgs: [partnerId],
          limit: 1,
        );
        if (partners.isEmpty)
          throw StateError('Livreur ou transporteur inactif/introuvable.');
      }

      final source = {
        for (final line in await _availableLines(txn, saleDocumentId))
          line['id'] as String: line
      };

      await txn.insert('deliveries', {
        'id': deliveryId,
        'delivery_number': number.trim(),
        'sale_document_id': saleDocumentId,
        'partner_id': partnerId,
        'status': 'PREPARING',
        'recipient_name': recipientName,
        'recipient_phone': recipientPhone,
        'delivery_address': address.trim(),
        'planned_at': plannedAt,
        'notes': notes,
        'created_by': createdBy,
        'created_at': now,
        'updated_at': now,
      });

      for (final line in lines) {
        await txn.insert('delivery_lines', {
          'id': _uuid.v4(),
          'delivery_id': deliveryId,
          'sale_line_id': line.saleLineId,
          'quantity': _reservedQuantity(line, source),
        });
      }

      await txn.insert('delivery_events', {
        'id': _uuid.v4(),
        'delivery_id': deliveryId,
        'old_status': null,
        'new_status': 'PREPARING',
        'event_note': 'Livraison créée',
        'event_by': createdBy,
        'event_at': now,
      });
      await StoreOperationQueue.recordDelivery(txn, deliveryId, createdBy);
    });

    return deliveryId;
  }

  Future<void> changeStatus({
    required String deliveryId,
    required String newStatus,
    String? note,
    String? eventBy,
    String? receivedBy,
  }) async {
    const allowed = [
      'PREPARING',
      'IN_TRANSIT',
      'DELIVERED',
      'FAILED',
      'CANCELLED'
    ];
    if (!allowed.contains(newStatus)) throw ArgumentError('Statut invalide.');

    await db.transaction((txn) async {
      final rows = await txn.query(
        'deliveries',
        where: 'id = ?',
        whereArgs: [deliveryId],
        limit: 1,
      );
      if (rows.isEmpty) throw StateError('Livraison introuvable.');
      final current = rows.first;
      final oldStatus = current['status'] as String;

      if (['DELIVERED', 'CANCELLED'].contains(oldStatus)) {
        throw StateError(
            'Une livraison clôturée ne peut plus changer de statut.');
      }
      if (!(transitions[oldStatus] ?? []).contains(newStatus)) {
        throw StateError(
            'Transition de statut non autorisée : $oldStatus → $newStatus.');
      }
      if (newStatus == 'DELIVERED' &&
          (receivedBy == null || receivedBy.trim().isEmpty)) {
        throw ArgumentError(
            'Le nom de la personne ayant réceptionné est obligatoire.');
      }

      if (newStatus == 'PREPARING') {
        final saleId = current['sale_document_id'] as String;
        final source = {
          for (final line in await _availableLines(txn, saleId))
            line['id'] as String: line
        };
        final lines = await txn.query('delivery_lines',
            where: 'delivery_id = ?', whereArgs: [deliveryId]);
        for (final line in lines) {
          _reservedQuantity(
              DeliveryLineInput(
                saleLineId: line['sale_line_id'] as String,
                quantity: (line['quantity'] as num).toDouble(),
              ),
              source);
        }
      }

      final now = _now();
      final update = <String, Object?>{
        'status': newStatus,
        'updated_at': now,
      };
      if (newStatus == 'IN_TRANSIT') update['dispatched_at'] = now;
      if (newStatus == 'DELIVERED') {
        update['delivered_at'] = now;
        update['received_by'] = receivedBy!.trim();
      }
      if (newStatus == 'FAILED') update['failure_reason'] = note;
      await txn.update('deliveries', update,
          where: 'id = ?', whereArgs: [deliveryId]);

      await txn.insert('delivery_events', {
        'id': _uuid.v4(),
        'delivery_id': deliveryId,
        'old_status': oldStatus,
        'new_status': newStatus,
        'event_note': note,
        'event_by': eventBy,
        'event_at': now,
      });
      await StoreOperationQueue.recordDelivery(txn, deliveryId, eventBy);
    });
  }

  Future<List<Map<String, Object?>>> listDeliveries({
    String? status,
    String? saleDocumentId,
    String? deliveryId,
  }) async {
    final filters = <String>[];
    final args = <Object?>[];
    if (status != null) {
      filters.add('d.status = ?');
      args.add(status);
    }
    if (saleDocumentId != null) {
      filters.add('d.sale_document_id = ?');
      args.add(saleDocumentId);
    }
    if (deliveryId != null) {
      filters.add('d.id = ?');
      args.add(deliveryId);
    }
    final where = filters.isEmpty ? '' : 'WHERE ${filters.join(' AND ')}';
    return db.rawQuery('''
      SELECT d.*, s.document_number AS sale_number,
             p.name AS delivery_partner, p.partner_type
      FROM deliveries d
      JOIN sales_documents s ON s.id = d.sale_document_id
      LEFT JOIN delivery_partners p ON p.id = d.partner_id
      $where
      ORDER BY COALESCE(d.planned_at, d.created_at) DESC
    ''', args);
  }

  Future<List<Map<String, Object?>>> deliveryHistory(String deliveryId) {
    return db.query(
      'delivery_events',
      where: 'delivery_id = ?',
      whereArgs: [deliveryId],
      orderBy: 'event_at ASC',
    );
  }
}
