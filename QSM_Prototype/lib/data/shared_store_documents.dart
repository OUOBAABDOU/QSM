import 'package:sqflite/sqflite.dart';

import 'mobile_store_protocol.dart';
import 'money.dart';

typedef _Row = Map<String, Object?>;

/// Snapshot and application of validated sale documents and deliveries shared
/// between the devices of one store. Identifiers stay identical on every
/// device; products, locations and customers are resolved through their store
/// identifiers.
class SharedStoreDocuments {
  static const _statuses = {
    'PREPARING',
    'IN_TRANSIT',
    'DELIVERED',
    'FAILED',
    'CANCELLED',
  };
  static const _partnerTypes = {'INTERNAL_DRIVER', 'EXTERNAL_CARRIER'};

  static Future<void> applyConsignmentReturn(Transaction txn, Object? raw, {
    required String operationId,
    required String storeId,
    required String actor,
    required String acceptedAt,
  }) async {
    final returned = _map(raw, 'retour de consigne');
    final existing = await txn.query('sale_consignment_returns',
        where: 'operation_id = ?', whereArgs: [operationId], limit: 1);
    if (existing.isNotEmpty) return;
    final lineId = _text(returned, 'consignment_line_id', 64);
    final saleId = _text(returned, 'sale_id', 64);
    final quantity = _number(returned['quantity'], 'quantité retournée');
    final amount = _minor(returned, 'amount_minor');
    final reason = _text(returned, 'reason', 500);
    final settlement = _text(returned, 'settlement', 16);
    final method = returned['payment_method'] as String?;
    final creditMinor = returned['credit_minor'] == null ? 0 : _minor(returned, 'credit_minor');
    final writeoffMinor = returned['writeoff_minor'] == null ? 0 : _minor(returned, 'writeoff_minor');
    if (quantity <= 0 || amount <= 0 || !{'cash', 'account'}.contains(settlement) ||
        settlement == 'cash' && (method == null || !paymentMethods.containsKey(method)) ||
        settlement == 'account' && creditMinor + writeoffMinor != amount) {
      throw StateError('Le retour de consigne partagé est invalide.');
    }
    final lines = await txn.rawQuery('''
      SELECT c.*, l.document_id, d.status, d.origin, d.customer_id
      FROM sale_consignment_lines c
      JOIN sales_document_lines l ON l.id = c.sale_line_id
      JOIN sales_documents d ON d.id = l.document_id
      WHERE c.id = ? AND l.document_id = ?
    ''', [lineId, saleId]);
    if (lines.isEmpty || lines.single['status'] != 'VALIDATED' ||
        lines.single['origin'] != 'STORE') {
      throw StateError('La vente de ce retour n’est pas encore synchronisée.');
    }
    final line = lines.single;
    final sold = (line['units_sold'] as num).toDouble();
    final previous = (line['units_returned'] as num).toDouble();
    if (!quantity.isFinite || quantity - (sold - previous) > (sold - previous) * 1e-12) {
      throw StateError('Le retour partagé dépasse les contenants vendus.');
    }
    final next = previous + quantity;
    final original = line['amount_minor'] as int;
    final expected = (original * next / sold).round() -
        (original * previous / sold).round();
    if (expected != amount) throw StateError('Le montant du retour de consigne est incohérent.');
    if (settlement == 'account') {
      final customerId = line['customer_id'] as String?;
      if (customerId == null) throw StateError('Associe un client à la vente avant de créditer la consigne.');
      for (final (entryId, entryAmount, description) in [
        (returned['credit_entry_id'] as String?, creditMinor, 'Consigne rendue · crédit'),
        (returned['writeoff_entry_id'] as String?, writeoffMinor, 'Consigne déduite · impayé'),
      ]) {
        if (entryAmount <= 0) continue;
        if (entryId == null) throw StateError('Une écriture du compte client est absente.');
        await txn.insert('qsm_store_customer_entries', {
          'id': entryId,
          'customer_id': customerId,
          'description': description,
          'signed_minor': -entryAmount,
          'recorded_at': acceptedAt,
          'sale_id': saleId,
        });
      }
    }
    await txn.update('sale_consignment_lines', {'units_returned': next},
        where: 'id = ?', whereArgs: [lineId]);
    await txn.insert('sale_consignment_returns', {
      'id': operationId,
      'consignment_line_id': lineId,
      'quantity': quantity,
      'amount_minor': amount,
      'settlement': settlement,
      'credit_minor': creditMinor,
      'writeoff_minor': writeoffMinor,
      'reason': reason,
      'operation_id': operationId,
      'store_id': storeId,
      'created_by': actor,
      'created_at': acceptedAt,
    });
  }

  /// Builds the shareable snapshot of a validated SALE document, or null when
  /// the document is not shareable (draft, quote or missing store links).
  static Future<_Row?> saleDocumentSnapshot(
      DatabaseExecutor txn, String saleId) async {
    final docs = await txn.query('sales_documents',
        where: 'id = ?', whereArgs: [saleId], limit: 1);
    if (docs.isEmpty) return null;
    final doc = docs.single;
    if (doc['document_type'] != 'SALE' || doc['status'] != 'VALIDATED') {
      return null;
    }
    final location = (await txn.query('stock_locations',
            columns: ['server_id'],
            where: 'id = ?',
            whereArgs: [doc['location_id']],
            limit: 1))
        .singleOrNull;
    if (location?['server_id'] == null) return null;
    String? customerId;
    final customer = doc['customer_id'] == null
        ? null
        : (await txn.query('customers',
                columns: ['id', 'store_customer_id'],
                where: 'id = ?',
                whereArgs: [doc['customer_id']],
                limit: 1))
            .singleOrNull;
    if (customer != null) {
      customerId =
          customer['store_customer_id'] as String? ?? customer['id'] as String;
    }
    final lines = await txn.rawQuery('''
      SELECT sl.id, p.server_id AS product_id, sl.quantity, sl.unit_price,
        sl.discount_rate, sl.tax_rate, sl.line_subtotal, sl.line_discount,
        sl.line_tax, sl.line_total, sl.entered_unit, sl.entered_quantity,
        sl.entered_unit_price, sl.stock_factor, sl.unit_cost_at_sale,
        c.id AS consignment_id, c.unit_name AS consignment_unit_name,
        c.units_sold AS consignment_units_sold, c.amount_minor AS consignment_amount_minor
      FROM sales_document_lines sl JOIN products p ON p.id = sl.product_id
      LEFT JOIN sale_consignment_lines c ON c.sale_line_id = sl.id
      WHERE sl.document_id = ? ORDER BY sl.rowid
    ''', [saleId]);
    if (lines.isEmpty) return null;
    return {
      'id': doc['id'],
      'document_number': doc['document_number'],
      'document_type': 'SALE',
      'sale_channel': doc['sale_channel'],
      'pricing_tier': doc['pricing_tier'],
      'payment_mode': doc['payment_mode'],
      'customer_id': customerId,
      'location_id': location!['server_id'],
      'document_date': doc['document_date'],
      'valid_until': doc['valid_until'],
      'status': 'VALIDATED',
      'subtotal_minor': amountInMinorUnits(doc['subtotal'] as num),
      'discount_total_minor': amountInMinorUnits(doc['discount_total'] as num),
      'tax_total_minor': amountInMinorUnits(doc['tax_total'] as num),
      'grand_total_minor': amountInMinorUnits(doc['grand_total'] as num),
      'consignment_total_minor': amountInMinorUnits(doc['consignment_total'] as num? ?? 0),
      'notes': doc['notes'],
      'created_by': doc['created_by'],
      'validated_at': doc['validated_at'],
      'credit_due_on': doc['credit_due_on'],
      'created_at': doc['created_at'],
      'updated_at': doc['updated_at'],
      'lines': [
        for (final line in lines)
          {
            'id': line['id'],
            'product_id': line['product_id'],
            'quantity': line['quantity'],
            'unit_price_minor': amountInMinorUnits(line['unit_price'] as num),
            'discount_rate': line['discount_rate'],
            'tax_rate': line['tax_rate'],
            'line_subtotal_minor':
                amountInMinorUnits(line['line_subtotal'] as num),
            'line_discount_minor':
                amountInMinorUnits(line['line_discount'] as num),
            'line_tax_minor': amountInMinorUnits(line['line_tax'] as num),
            'line_total_minor': amountInMinorUnits(line['line_total'] as num),
            'entered_unit': line['entered_unit'],
            'entered_quantity': line['entered_quantity'],
            'entered_unit_price_minor': line['entered_unit_price'] == null
                ? null
                : amountInMinorUnits(line['entered_unit_price'] as num),
            'stock_factor': line['stock_factor'],
            'unit_cost_minor_at_sale': line['unit_cost_at_sale'] == null
                ? null
                : amountInMinorUnits(line['unit_cost_at_sale'] as num),
            'consignment_id': line['consignment_id'],
            'consignment_unit_name': line['consignment_unit_name'],
            'consignment_units_sold': line['consignment_units_sold'],
            'consignment_amount_minor': line['consignment_amount_minor'],
          }
      ],
    };
  }

  /// Applies a shared sale document snapshot. Existing documents are verified
  /// and completed instead of duplicated.
  static Future<void> applySaleDocument(Transaction txn, Object? raw,
      {required String actor}) async {
    final doc = _map(raw, 'document de vente');
    final id = _text(doc, 'id', 64);
    final number = _text(doc, 'document_number', 160);
    if (_text(doc, 'document_type', 16) != 'SALE' ||
        _text(doc, 'status', 16) != 'VALIDATED') {
      throw StateError('Le document de vente partagé est invalide.');
    }
    final paymentMode = _optional(doc, 'payment_mode', 12);
    if (paymentMode != null && !{'CASH', 'CREDIT'}.contains(paymentMode)) {
      throw StateError('Le mode de paiement de la vente est invalide.');
    }
    final channel = _optional(doc, 'sale_channel', 12);
    if (channel != null && !{'RETAIL', 'WHOLESALE'}.contains(channel)) {
      throw StateError('Le canal de la vente est invalide.');
    }
    final tier = _optional(doc, 'pricing_tier', 16);
    if (tier != null &&
        !{'RETAIL', 'WHOLESALE', 'PROFESSIONAL'}.contains(tier)) {
      throw StateError('Le tarif de la vente est invalide.');
    }
    final subtotal = _minor(doc, 'subtotal_minor');
    final discount = _minor(doc, 'discount_total_minor');
    final tax = _minor(doc, 'tax_total_minor');
    final grand = _minor(doc, 'grand_total_minor');
    final consignment = _optionalMinor(doc['consignment_total_minor']) ?? 0;
    if (grand != subtotal - discount + tax + consignment) {
      throw StateError('Le total de la vente partagée est incohérent.');
    }
    final location =
        await _serverId(txn, 'stock_locations', _text(doc, 'location_id', 100));
    final customer = await _customer(txn, doc['customer_id']);
    final lines = _rows(doc['lines'], 'lignes de vente', 300);
    if (lines.isEmpty) {
      throw StateError('La vente partagée ne contient aucune ligne.');
    }
    final prepared = <_Row>[];
    var sumSubtotal = 0, sumDiscount = 0, sumTax = 0, sumTotal = 0, sumConsignment = 0;
    for (final line in lines) {
      final entry = await _saleLine(txn, line);
      sumSubtotal += entry['line_subtotal_minor'] as int;
      sumDiscount += entry['line_discount_minor'] as int;
      sumTax += entry['line_tax_minor'] as int;
      sumTotal += entry['line_total_minor'] as int;
      sumConsignment += entry['consignment_amount_minor'] as int;
      prepared.add(entry);
    }
    if (sumSubtotal != subtotal ||
        sumDiscount != discount ||
        sumTax != tax ||
        sumTotal + sumConsignment != grand || sumConsignment != consignment) {
      throw StateError('Les lignes de la vente partagée sont incohérentes.');
    }

    final existing = (await txn.query('sales_documents',
            where: 'id = ?', whereArgs: [id], limit: 1))
        .singleOrNull;
    if (existing != null) {
      if (existing['document_number'] != number ||
          existing['status'] != 'VALIDATED') {
        throw StateError(
            'Le document de vente partagé diffère du document local.');
      }
      await txn.update('sales_documents', {
        'subtotal': subtotal / 100,
        'discount_total': discount / 100,
        'tax_total': tax / 100,
        'grand_total': grand / 100,
        'consignment_total': consignment / 100,
      }, where: 'id = ?', whereArgs: [id]);
      await _completeLines(txn, id, prepared);
      return;
    }
    final collision = await txn.query('sales_documents',
        columns: ['id'],
        where: 'document_number = ? COLLATE NOCASE',
        whereArgs: [number],
        limit: 1);
    if (collision.isNotEmpty) {
      throw StateError(
          'Le numéro de cette vente est déjà utilisé par un autre document.');
    }
    await txn.insert('sales_documents', {
      'id': id,
      'document_number': number,
      'document_type': 'SALE',
      'sale_channel': channel,
      'pricing_tier': tier,
      'payment_mode': paymentMode,
      'customer_id': customer,
      'location_id': location,
      'document_date': _text(doc, 'document_date', 40),
      'valid_until': _optional(doc, 'valid_until', 40),
      'status': 'VALIDATED',
      'subtotal': subtotal / 100,
      'discount_total': discount / 100,
      'tax_total': tax / 100,
      'grand_total': grand / 100,
      'consignment_total': consignment / 100,
      'notes': _optional(doc, 'notes', 2000),
      'created_by': _optional(doc, 'created_by', 120) ?? actor,
      'validated_at': _optional(doc, 'validated_at', 40),
      'credit_due_on': _optional(doc, 'credit_due_on', 40),
      'origin': 'STORE',
      'created_at': _text(doc, 'created_at', 40),
      'updated_at': _text(doc, 'updated_at', 40),
    });
    for (final line in prepared) {
      await txn.insert('sales_document_lines', {
        'id': line['id'],
        'document_id': id,
        'product_id': line['product_id'],
        'quantity': line['quantity'],
        'unit_price': (line['unit_price_minor'] as int) / 100,
        'discount_rate': line['discount_rate'],
        'tax_rate': line['tax_rate'],
        'line_subtotal': (line['line_subtotal_minor'] as int) / 100,
        'line_discount': (line['line_discount_minor'] as int) / 100,
        'line_tax': (line['line_tax_minor'] as int) / 100,
        'line_total': (line['line_total_minor'] as int) / 100,
        'entered_unit': line['entered_unit'],
        'entered_quantity': line['entered_quantity'],
        'entered_unit_price': line['entered_unit_price_minor'] == null
            ? null
            : (line['entered_unit_price_minor'] as int) / 100,
        'stock_factor': line['stock_factor'],
        'unit_cost_at_sale': line['unit_cost_minor_at_sale'] == null
            ? null
            : (line['unit_cost_minor_at_sale'] as int) / 100,
      });
      await _insertConsignmentLine(txn, line);
    }
  }

  /// Applies a shared delivery operation. The embedded sale document is
  /// applied first so the delivery can reference it on every device.
  static Future<void> applyDelivery(Transaction txn, Object? raw,
      {required String actor}) async {
    final delivery = _map(raw, 'livraison');
    final saleDocument = delivery['sale_document'];
    if (saleDocument == null) {
      throw StateError('La livraison partagée ne contient pas sa vente.');
    }
    await applySaleDocument(txn, saleDocument, actor: actor);
    final id = _text(delivery, 'id', 64);
    final number = _text(delivery, 'delivery_number', 120);
    final saleId = _text(delivery, 'sale_document_id', 64);
    final status = _text(delivery, 'status', 16);
    if (!_statuses.contains(status)) {
      throw StateError('Le statut de la livraison partagée est invalide.');
    }
    final address = _text(delivery, 'delivery_address', 500);
    final createdAt = _text(delivery, 'created_at', 40);
    final updatedAt = _text(delivery, 'updated_at', 40);
    final partner = await _partner(txn, delivery['partner']);

    final existing = (await txn.query('deliveries',
            where: 'id = ?', whereArgs: [id], limit: 1))
        .singleOrNull;
    if (existing != null) {
      if (existing['delivery_number'] != number ||
          existing['sale_document_id'] != saleId) {
        throw StateError(
            'La livraison partagée diffère de la livraison locale.');
      }
      await txn.update(
          'deliveries',
          {
            'partner_id': partner,
            'status': status,
            'recipient_name': _optional(delivery, 'recipient_name', 160),
            'recipient_phone': _optional(delivery, 'recipient_phone', 60),
            'delivery_address': address,
            'planned_at': _optional(delivery, 'planned_at', 40),
            'dispatched_at': _optional(delivery, 'dispatched_at', 40),
            'delivered_at': _optional(delivery, 'delivered_at', 40),
            'received_by': _optional(delivery, 'received_by', 160),
            'failure_reason': _optional(delivery, 'failure_reason', 500),
            'notes': _optional(delivery, 'notes', 2000),
            'updated_at': updatedAt,
          },
          where: 'id = ?',
          whereArgs: [id]);
    } else {
      final collision = await txn.query('deliveries',
          columns: ['id'],
          where: 'delivery_number = ? COLLATE NOCASE',
          whereArgs: [number],
          limit: 1);
      if (collision.isNotEmpty) {
        throw StateError(
            'Le numéro de cette livraison est déjà utilisé par une autre livraison.');
      }
      await txn.insert('deliveries', {
        'id': id,
        'delivery_number': number,
        'sale_document_id': saleId,
        'partner_id': partner,
        'status': status,
        'recipient_name': _optional(delivery, 'recipient_name', 160),
        'recipient_phone': _optional(delivery, 'recipient_phone', 60),
        'delivery_address': address,
        'planned_at': _optional(delivery, 'planned_at', 40),
        'dispatched_at': _optional(delivery, 'dispatched_at', 40),
        'delivered_at': _optional(delivery, 'delivered_at', 40),
        'received_by': _optional(delivery, 'received_by', 160),
        'failure_reason': _optional(delivery, 'failure_reason', 500),
        'notes': _optional(delivery, 'notes', 2000),
        'created_by': _optional(delivery, 'created_by', 120) ?? actor,
        'created_at': createdAt,
        'updated_at': updatedAt,
      });
    }
    await _lines(txn, id, delivery['lines']);
    await _events(txn, id, delivery['events']);
  }

  static Future<_Row> _saleLine(Transaction txn, _Row raw) async {
    final line = _map(raw, 'ligne de vente');
    final id = _text(line, 'id', 64);
    final product =
        await _serverId(txn, 'products', _text(line, 'product_id', 100));
    final quantity = _quantity(line['quantity']);
    final subtotal = _minor(line, 'line_subtotal_minor');
    final discount = _minor(line, 'line_discount_minor');
    final tax = _minor(line, 'line_tax_minor');
    final total = _minor(line, 'line_total_minor');
    if (total != subtotal - discount + tax) {
      throw StateError('Le total d’une ligne de vente est incohérent.');
    }
    final rate = _number(line['discount_rate'], 'remise');
    final taxRate = _number(line['tax_rate'], 'taxe');
    if (rate < 0 || rate > 100 || taxRate < 0 || taxRate > 100) {
      throw StateError('La remise ou la taxe d’une ligne est invalide.');
    }
    final factor = _number(line['stock_factor'], 'conversion');
    if (factor <= 0)
      throw StateError('La conversion de la ligne est invalide.');
    return {
      'id': id,
      'product_id': product,
      'quantity': quantity,
      'unit_price_minor': _minor(line, 'unit_price_minor'),
      'discount_rate': rate,
      'tax_rate': taxRate,
      'line_subtotal_minor': subtotal,
      'line_discount_minor': discount,
      'line_tax_minor': tax,
      'line_total_minor': total,
      'entered_unit': _optional(line, 'entered_unit', 100),
      'entered_quantity': _optionalNumber(line, 'entered_quantity'),
      'entered_unit_price_minor':
          _optionalMinor(line, 'entered_unit_price_minor'),
      'stock_factor': factor,
      'unit_cost_minor_at_sale':
          _optionalMinor(line, 'unit_cost_minor_at_sale'),
      'consignment_id': _optional(line, 'consignment_id', 64),
      'consignment_unit_name': _optional(line, 'consignment_unit_name', 100),
      'consignment_units_sold': _optionalNumber(line['consignment_units_sold']),
      'consignment_amount_minor':
          _optionalMinor(line['consignment_amount_minor']) ?? 0,
    };
  }

  static Future<void> _completeLines(
      Transaction txn, String documentId, List<_Row> prepared) async {
    final existing = await txn.query('sales_document_lines',
        where: 'document_id = ?', whereArgs: [documentId]);
    final byId = {for (final row in existing) row['id']: row};
    for (final line in prepared) {
      final found = byId[line['id']];
      if (found == null) {
        await txn.insert('sales_document_lines', {
          'id': line['id'],
          'document_id': documentId,
          'product_id': line['product_id'],
          'quantity': line['quantity'],
          'unit_price': (line['unit_price_minor'] as int) / 100,
          'discount_rate': line['discount_rate'],
          'tax_rate': line['tax_rate'],
          'line_subtotal': (line['line_subtotal_minor'] as int) / 100,
          'line_discount': (line['line_discount_minor'] as int) / 100,
          'line_tax': (line['line_tax_minor'] as int) / 100,
          'line_total': (line['line_total_minor'] as int) / 100,
          'entered_unit': line['entered_unit'],
          'entered_quantity': line['entered_quantity'],
          'entered_unit_price': line['entered_unit_price_minor'] == null
              ? null
              : (line['entered_unit_price_minor'] as int) / 100,
          'stock_factor': line['stock_factor'],
          'unit_cost_at_sale': line['unit_cost_minor_at_sale'] == null
              ? null
              : (line['unit_cost_minor_at_sale'] as int) / 100,
        });
      } else if (found['product_id'] != line['product_id']) {
        throw StateError('Une ligne de la vente partagée diffère du local.');
      }
      await _insertConsignmentLine(txn, line);
    }
  }

  static Future<void> _insertConsignmentLine(Transaction txn, _Row line) async {
    final amount = line['consignment_amount_minor'] as int? ?? 0;
    if (amount <= 0) return;
    final saleLineId = line['id'] as String;
    final existing = await txn.query('sale_consignment_lines',
        columns: ['id'],
        where: 'sale_line_id = ?',
        whereArgs: [saleLineId],
        limit: 1);
    if (existing.isNotEmpty) return;
    final unitName = line['consignment_unit_name'] as String?;
    final unitsSold = line['consignment_units_sold'] as num?;
    final consignmentId = line['consignment_id'] as String?;
    if (unitName == null || unitName.isEmpty || unitsSold == null ||
        unitsSold <= 0 || consignmentId == null) {
      throw StateError('La consigne d’une ligne partagée est incomplète.');
    }
    await txn.insert('sale_consignment_lines', {
      'id': consignmentId,
      'sale_line_id': saleLineId,
      'unit_name': unitName,
      'units_sold': unitsSold,
      'amount_minor': amount,
    });
  }

  static Future<String?> _partner(Transaction txn, Object? raw) async {
    if (raw == null) return null;
    final partner = _map(raw, 'partenaire de livraison');
    final id = _text(partner, 'id', 64);
    final type = _text(partner, 'partner_type', 24);
    if (!_partnerTypes.contains(type)) {
      throw StateError('Le type de partenaire de livraison est invalide.');
    }
    final name = _text(partner, 'name', 160);
    final fields = {
      'id': id,
      'partner_type': type,
      'name': name,
      'phone': _optional(partner, 'phone', 60),
      'vehicle_info': _optional(partner, 'vehicle_info', 160),
      'company_name': _optional(partner, 'company_name', 160),
      'active': 1,
      'notes': _optional(partner, 'notes', 2000),
      'created_at': _text(partner, 'created_at', 40),
      'updated_at': _text(partner, 'updated_at', 40),
    };
    await txn.insert('delivery_partners', fields,
        conflictAlgorithm: ConflictAlgorithm.replace);
    return id;
  }

  static Future<void> _lines(
      Transaction txn, String deliveryId, Object? raw) async {
    final lines = _rows(raw, 'lignes de livraison', 500);
    if (lines.isEmpty) {
      throw StateError('La livraison partagée ne contient aucune ligne.');
    }
    final existing = await txn.query('delivery_lines',
        where: 'delivery_id = ?', whereArgs: [deliveryId]);
    final byId = {for (final row in existing) row['id']: row};
    for (final item in lines) {
      final line = _map(item, 'ligne de livraison');
      final id = _text(line, 'id', 64);
      final saleLine = _text(line, 'sale_line_id', 64);
      final quantity = _quantity(line['quantity']);
      final found = byId[id];
      if (found != null) {
        if (found['sale_line_id'] != saleLine ||
            ((found['quantity'] as num) - quantity).abs() > 0.000001) {
          throw StateError('Une ligne de livraison diffère du local.');
        }
        continue;
      }
      await txn.insert('delivery_lines', {
        'id': id,
        'delivery_id': deliveryId,
        'sale_line_id': saleLine,
        'quantity': quantity,
      });
    }
  }

  static Future<void> _events(
      Transaction txn, String deliveryId, Object? raw) async {
    for (final item in _rows(raw, 'événements de livraison', 500)) {
      final event = _map(item, 'événement de livraison');
      final id = _text(event, 'id', 64);
      final newStatus = _text(event, 'new_status', 16);
      if (!_statuses.contains(newStatus)) {
        throw StateError('Le statut d’un événement de livraison est invalide.');
      }
      final oldStatus = _optional(event, 'old_status', 16);
      if (oldStatus != null && !_statuses.contains(oldStatus)) {
        throw StateError('L’ancien statut d’un événement est invalide.');
      }
      final fields = {
        'id': id,
        'delivery_id': deliveryId,
        'old_status': oldStatus,
        'new_status': newStatus,
        'event_note': _optional(event, 'event_note', 500),
        'event_by': _optional(event, 'event_by', 120),
        'event_at': _text(event, 'event_at', 40),
      };
      await txn.insert('delivery_events', fields,
          conflictAlgorithm: ConflictAlgorithm.ignore);
    }
  }

  static Future<String> _serverId(
      Transaction txn, String table, String serverId) async {
    final rows = await txn.query(table,
        columns: ['id'],
        where: 'server_id = ? AND active = 1',
        whereArgs: [serverId],
        limit: 1);
    if (rows.isEmpty) {
      throw StateError(table == 'products'
          ? 'Un article du magasin manque dans le catalogue local.'
          : 'Un emplacement du magasin manque dans la base locale.');
    }
    return rows.single['id'] as String;
  }

  static Future<String?> _customer(Transaction txn, Object? canonical) async {
    if (canonical == null) return null;
    if (canonical is! String || canonical.isEmpty || canonical.length > 64) {
      throw StateError('Le client de la vente partagée est illisible.');
    }
    for (final column in ['store_customer_id', 'id']) {
      final rows = await txn.query('customers',
          columns: ['id'],
          where: '$column = ?',
          whereArgs: [canonical],
          limit: 1);
      if (rows.isNotEmpty) return rows.single['id'] as String;
    }
    return null;
  }

  static _Row _map(Object? raw, String label) {
    if (raw is! Map) throw StateError('La $label partagée est illisible.');
    return Map<String, Object?>.from(raw);
  }

  static List<_Row> _rows(Object? raw, String label, int max) {
    if (raw is! List || raw.length > max) {
      throw StateError('Les $label partagées sont illisibles.');
    }
    return [for (final item in raw) _map(item, label)];
  }

  static String _text(_Row row, String key, int max) {
    final value = row[key];
    if (value is! String ||
        value.trim().isEmpty ||
        value.length > max ||
        value.contains('\u0000')) {
      throw StateError('La $key de l’opération partagée est invalide.');
    }
    return value.trim();
  }

  static String? _optional(_Row row, String key, int max) {
    final value = row[key];
    if (value == null) return null;
    if (value is! String || value.length > max || value.contains('\u0000')) {
      throw StateError('La $key de l’opération partagée est invalide.');
    }
    return value.trim().isEmpty ? null : value.trim();
  }

  static int _minor(_Row row, String key) {
    final value = row[key];
    if (value is! int || value < 0 || value > maxMobileMinor) {
      throw StateError('Le montant $key de l’opération partagée est invalide.');
    }
    return value;
  }

  static int? _optionalMinor(_Row row, String key) {
    final value = row[key];
    if (value == null) return null;
    if (value is! int || value < 0 || value > maxMobileMinor) {
      throw StateError('Le montant $key de l’opération partagée est invalide.');
    }
    return value;
  }

  static double _quantity(Object? value) {
    final quantity =
        value is num ? value.toDouble() : double.tryParse('$value');
    if (quantity == null ||
        !quantity.isFinite ||
        quantity <= 0 ||
        quantity >= 1e12) {
      throw StateError('La quantité de l’opération partagée est invalide.');
    }
    return quantity;
  }

  static double _number(Object? value, String key) {
    final number = value is num ? value.toDouble() : double.tryParse('$value');
    if (number == null || !number.isFinite) {
      throw StateError('La valeur $key de l’opération partagée est invalide.');
    }
    return number;
  }

  static double? _optionalNumber(_Row row, String key) {
    final value = row[key];
    if (value == null) return null;
    final number = value is num ? value.toDouble() : double.tryParse('$value');
    if (number == null || !number.isFinite) {
      throw StateError('La valeur $key de l’opération partagée est invalide.');
    }
    return number;
  }
}
