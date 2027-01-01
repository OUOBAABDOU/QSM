import 'dart:convert';

import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../models/cash_payment_input.dart';
import 'mobile_store_protocol.dart';
import 'mobile_store_scope.dart';
import 'money.dart';
import 'operation_transaction.dart';
import 'shared_credit_ledger.dart';
import 'shared_store_documents.dart';
import 'store_offline_stock.dart';

typedef _Row = Map<String, Object?>;

class StoreOperationQueue {
  StoreOperationQueue._(this._db, this._link, this._requiresQuota);

  final Transaction _db;
  final _Row _link;
  final bool _requiresQuota;
  static const _maxMinor = 9000000000000000;

  static Future<StoreOperationQueue?> _active(Transaction txn,
      {bool sale = false}) async {
    // Older database versions and standalone installations can still write stock.
    final tables = await txn.rawQuery('''
      SELECT name FROM sqlite_master WHERE type = 'table'
      AND name IN ('qsm_outgoing_operations', 'qsm_offline_stock')
    ''');
    final names = tables.map((table) => table['name']).toSet();
    if (!names.contains('qsm_outgoing_operations')) return null;
    final requiresQuota = names.contains('qsm_offline_stock');
    final links = await txn.rawQuery('''
      SELECT d.device_id, d.store_id, d.login, d.role,
        s.store_id AS source_store_id, s.feed_position
      FROM qsm_store_devices d
      JOIN qsm_settings i ON i.key = 'install_device_id' AND i.value = d.device_id
      LEFT JOIN qsm_starting_stock s ON s.store_id = d.store_id
    ''');
    final link = links.singleOrNull;
    if (link?['feed_position'] == null &&
        await MobileStoreScope.of(txn) != MobileStoreScope.standalone) {
      throw StateError(
          'Vérifie l’association et le stock de départ du téléphone hôte avant de valider cette opération.');
    }
    if (sale && requiresQuota && link?['feed_position'] == null) {
      final source = await txn.query('qsm_starting_stock',
          columns: ['store_id'], limit: 1);
      if (link != null || source.isNotEmpty) {
        throw StateError(
            'Vérifie l’association et le stock de départ avant de vendre pour ce magasin.');
      }
    }
    if (link == null || link['source_store_id'] == null) return null;
    return StoreOperationQueue._(txn, link, requiresQuota);
  }

  static Future<void> recordReceipt(
    Transaction txn, {
    required String id,
    required String? reference,
    bool fromPurchase = false,
    String? actorId,
  }) async {
    final queue = await _active(txn);
    if (queue == null) return;
    final source = fromPurchase
        ? 'JOIN purchase_receipt_lines r ON r.stock_movement_id = m.id WHERE r.receipt_id = ?'
        : 'WHERE m.id = ?';
    final movements = await txn.rawQuery('''
      $_stockQuery
      $source
      ORDER BY m.rowid
    ''', [id]);
    await queue._record(id, 'RECEIPT', reference, actorId,
        movements: movements);
  }

  static Future<void> recordPurchase(
      Transaction txn, MobileRow operation, String actorId) async {
    final queue = await _active(txn);
    if (queue == null ||
        !{'OWNER', 'STOCK_KEEPER'}.contains(queue._link['role'])) {
      throw StateError('Associe cet appareil à un compte autorisé aux achats.');
    }
    await queue._recordDocument(operation, actorId);
  }

  static Future<void> recordCustomer(
      Transaction txn, MobileRow operation, String actorId) async {
    final queue = await _active(txn);
    if (queue == null || !{'OWNER', 'CASHIER'}.contains(queue._link['role'])) {
      throw StateError(
          'Associe cet appareil à un compte autorisé aux clients.');
    }
    await queue._recordDocument(operation, actorId);
  }

  Future<void> _recordDocument(MobileRow operation, String actorId) async {
    final store = _link['store_id'];
    final reference = operation['reference'];
    final kind = operation['kind'];
    final queued = await _db.query('qsm_outgoing_operations',
        columns: ['id'],
        where: "store_id = ? AND kind = ? AND reference = ? COLLATE NOCASE "
            "AND state = 'PENDING'",
        whereArgs: [store, kind, reference],
        limit: 1);
    if (queued.isNotEmpty) {
      throw StateError('Cette référence est déjà en attente d’envoi.');
    }
    await _db.insert('qsm_outgoing_operations', {
      'id': operation['id'],
      'store_id': store,
      'server_login': _link['login'],
      'kind': kind,
      'reference': reference,
      'actor_user_id': actorId,
      'state': 'PENDING',
      'created_at': utcNow(),
      'payload': jsonEncode(operation),
    });
  }

  static Future<void> recordTransfer(
    Transaction txn, {
    required String productId,
    required String fromLocationId,
    required String toLocationId,
    required double quantity,
    String? reference,
    String? actorId,
  }) async {
    final queue = await _active(txn);
    if (queue == null) return;
    final product = (await txn.query('products',
            columns: ['sku', 'server_id', 'active'],
            where: 'id = ?',
            whereArgs: [productId]))
        .single;
    Future<MobileRow> location(String id) async =>
        (await txn.query('stock_locations',
                columns: ['code', 'server_id', 'active'],
                where: 'id = ?',
                whereArgs: [id]))
            .single;
    final from = await location(fromLocationId);
    final to = await location(toLocationId);
    await queue
        ._record(const Uuid().v4(), 'TRANSFER', reference, actorId, movements: [
      _stockLine(from, product, -quantity),
      _stockLine(to, product, quantity),
    ]);
  }

  static Future<void> recordAdjustment(
    Transaction txn, {
    required List<({String productId, String locationId, double delta})> lines,
    String? reference,
    String? actorId,
  }) async {
    final queue = await _active(txn);
    if (queue == null) return;
    final movements = <_Row>[];
    for (final line in lines) {
      if (line.delta == 0) continue;
      final product = (await txn.query('products',
              columns: ['sku', 'server_id', 'active'],
              where: 'id = ?',
              whereArgs: [line.productId]))
          .single;
      final location = (await txn.query('stock_locations',
              columns: ['code', 'server_id', 'active'],
              where: 'id = ?',
              whereArgs: [line.locationId]))
          .single;
      movements.add(_stockLine(location, product, line.delta));
    }
    if (movements.isEmpty) return;
    await queue._record(const Uuid().v4(), 'ADJUSTMENT', reference, actorId,
        movements: movements);
  }

  static _Row _stockLine(MobileRow location, MobileRow product, double delta) =>
      {
        'sku': product['sku'],
        'location_code': location['code'],
        'product_id': product['server_id'],
        'location_id': location['server_id'],
        'product_active': product['active'],
        'location_active': location['active'],
        'lot_id': null,
        'serial_id': null,
        'delta': delta,
      };

  static Future<void> recordSale(Transaction txn, String id, String? actorId,
      {String? registerId,
      Map<String, Object?>? consignmentCreditApplication}) async {
    final queue = await _active(txn, sale: true);
    if (queue == null) return;
    final sale = (await txn.query('sales_documents',
            columns: ['document_number', 'grand_total', 'customer_id'],
            where: 'id = ?',
            whereArgs: [id]))
        .single;
    final movements = await txn.rawQuery('''
      $_stockQuery
      JOIN sales_document_lines sl ON sl.id = m.source_line_id
      WHERE sl.document_id = ? AND m.movement_type = 'ISSUE'
      ORDER BY m.rowid
    ''', [id]);
    final payments = await txn.rawQuery('''
      SELECT id, payment_method AS method, amount_minor FROM cash_transactions
      WHERE sale_id = ? AND transaction_type = 'payment' ORDER BY rowid
    ''', [id]);
    final document = await SharedStoreDocuments.saleDocumentSnapshot(txn, id);
    if (document == null) {
      throw StateError('Le document de vente ne peut pas être partagé.');
    }
    await queue._record(id, 'SALE', sale['document_number'] as String, actorId,
        movements: movements,
        payments: payments,
        registerId: registerId,
        total: amountInMinorUnits(sale['grand_total'] as num),
        extra: {
          'document': document,
          if (consignmentCreditApplication != null)
            'consignment_credit_application': {
              'id': consignmentCreditApplication['id'],
              'customer_id': document['customer_id'],
              'amount_minor': consignmentCreditApplication['signed_minor'],
              'payment_entry_id': consignmentCreditApplication['payment_entry_id'],
            },
        });
  }

  static Future<void> recordCreditSale(
    Transaction txn,
    MobileRow sale,
    String actorId,
    String registerId,
    List<MobileRow> payments,
    MobileRow credit,
    {Map<String, Object?>? consignmentCreditApplication}) async {
    final queue = await _active(txn, sale: true);
    if (queue == null) throw StateError('Initialise le stock du magasin.');
    final id = sale['id'] as String;
    final movements = await txn.rawQuery('''
      SELECT p.sku, l.code AS location_code, p.server_id AS product_id,
        l.server_id AS location_id, p.active AS product_active,
        l.active AS location_active, -sl.quantity AS delta
      FROM sales_document_lines sl JOIN products p ON p.id = sl.product_id
      JOIN sales_documents d ON d.id = sl.document_id
      JOIN stock_locations l ON l.id = d.location_id
      WHERE d.id = ? ORDER BY sl.rowid
    ''', [id]);
    final document = await SharedStoreDocuments.saleDocumentSnapshot(txn, id);
    if (document == null) {
      throw StateError('Le document de vente ne peut pas être partagé.');
    }
    await queue._record(id, 'SALE', sale['document_number'] as String, actorId,
        credit: credit,
        movements: movements,
        payments: payments,
        registerId: registerId,
        total: amountInMinorUnits(sale['grand_total'] as num),
        extra: {
          'document': document,
          if (consignmentCreditApplication != null)
            'consignment_credit_application': {
              'id': consignmentCreditApplication['id'],
              'customer_id': document['customer_id'],
              'amount_minor': consignmentCreditApplication['signed_minor'],
              'payment_entry_id': consignmentCreditApplication['payment_entry_id'],
            },
        });
  }

  static Future<void> recordConsignmentReturn(
    Transaction txn, {
    required String operationId,
    required String consignmentLineId,
    required String saleId,
    required double quantity,
    required int amountMinor,
    required String settlement,
    String? paymentMethod,
    int creditMinor = 0,
    int writeoffMinor = 0,
    String? creditEntryId,
    String? writeoffEntryId,
    required String reason,
    required String reference,
    String? actorId,
  }) async {
    final queue = await _active(txn);
    if (queue == null) {
      throw StateError('La liaison au magasin ne permet pas de synchroniser ce retour.');
    }
    await queue._record(operationId, 'CONSIGNMENT', reference, actorId,
        saleId: saleId,
        extra: {
          'consignment_return': {
            'consignment_line_id': consignmentLineId,
            'sale_id': saleId,
            'quantity': quantity,
            'amount_minor': amountMinor,
            'settlement': settlement,
            if (paymentMethod != null) 'payment_method': paymentMethod,
            if (settlement == 'account') ...{
              'credit_minor': creditMinor,
              'writeoff_minor': writeoffMinor,
              'credit_entry_id': creditEntryId,
              'writeoff_entry_id': writeoffEntryId,
            },
            'reason': reason,
          },
        });
  }

  static Future<void> recordDelivery(
      Transaction txn, String deliveryId, String? actorId) async {
    final queue = await _active(txn);
    if (queue == null) return;
    final delivery = (await txn.query('deliveries',
            where: 'id = ?', whereArgs: [deliveryId], limit: 1))
        .singleOrNull;
    if (delivery == null) return;
    final saleDocument = await SharedStoreDocuments.saleDocumentSnapshot(
        txn, delivery['sale_document_id'] as String);
    if (saleDocument == null) {
      throw StateError(
          'La vente de cette livraison ne peut pas être partagée.');
    }
    final partner = delivery['partner_id'] == null
        ? null
        : (await txn.query('delivery_partners',
                where: 'id = ?', whereArgs: [delivery['partner_id']], limit: 1))
            .singleOrNull;
    final lines = await txn.query('delivery_lines',
        where: 'delivery_id = ?', whereArgs: [deliveryId], orderBy: 'rowid');
    final events = await txn.query('delivery_events',
        where: 'delivery_id = ?',
        whereArgs: [deliveryId],
        orderBy: 'event_at, rowid');
    final operationId = const Uuid().v4();
    await queue._record(operationId, 'DELIVERY',
        delivery['delivery_number'] as String?, actorId,
        extra: {
          'delivery': {
            'id': deliveryId,
            'delivery_number': delivery['delivery_number'],
            'sale_document_id': delivery['sale_document_id'],
            'sale_document': saleDocument,
            'partner': partner == null
                ? null
                : {
                    for (final key in const [
                      'id',
                      'partner_type',
                      'name',
                      'phone',
                      'vehicle_info',
                      'company_name',
                      'notes',
                      'created_at',
                      'updated_at',
                    ])
                      key: partner[key],
                  },
            'status': delivery['status'],
            'recipient_name': delivery['recipient_name'],
            'recipient_phone': delivery['recipient_phone'],
            'delivery_address': delivery['delivery_address'],
            'planned_at': delivery['planned_at'],
            'dispatched_at': delivery['dispatched_at'],
            'delivered_at': delivery['delivered_at'],
            'received_by': delivery['received_by'],
            'failure_reason': delivery['failure_reason'],
            'notes': delivery['notes'],
            'created_by': delivery['created_by'],
            'created_at': delivery['created_at'],
            'updated_at': delivery['updated_at'],
            'lines': [
              for (final line in lines)
                {
                  'id': line['id'],
                  'sale_line_id': line['sale_line_id'],
                  'quantity': line['quantity'],
                }
            ],
            'events': [
              for (final event in events)
                {
                  'id': event['id'],
                  'old_status': event['old_status'],
                  'new_status': event['new_status'],
                  'event_note': event['event_note'],
                  'event_by': event['event_by'],
                  'event_at': event['event_at'],
                }
            ],
          }
        });
  }

  static Future<void> recordCreditPayment(
    Transaction txn,
    String id,
    String creditId,
    String reference,
    String actorId,
    MobileRow payment,
  ) async {
    final queue = await _active(txn);
    if (queue == null) throw StateError('Initialise le stock du magasin.');
    await queue._record(id, creditPaymentOperation, reference, actorId,
        creditId: creditId, payments: [payment]);
  }

  static Future<void> recordPayment(Transaction txn, String id,
      CashPaymentInput input, String? actorId) async {
    final queue = await _active(txn);
    if (queue == null) return;
    final sale = input.saleId;
    final shared = sale == null
        ? null
        : (await txn.query('qsm_outgoing_operations',
                columns: ['reference', 'state'],
                where: "store_id = ? AND id = ? AND kind = 'SALE'",
                whereArgs: [queue._link['store_id'], sale]))
            .singleOrNull;
    await queue._record(id, 'PAYMENT',
        input.reference ?? shared?['reference'] as String?, actorId,
        saleId: sale,
        reason: sale != null && (shared == null || shared['state'] == 'REVIEW')
            ? 'La vente liée à ce règlement doit être rapprochée du magasin.'
            : null,
        payments: [
          {
            'id': id,
            'method': input.paymentMethod,
            'amount_minor': input.amountMinor
          }
        ]);
  }

  static const _stockQuery = '''
    SELECT p.sku, l.code AS location_code, p.server_id AS product_id, l.server_id AS location_id,
      p.active AS product_active, l.active AS location_active,
      m.lot_id, m.serial_id,
      CASE WHEN m.to_location_id IS NULL THEN -m.quantity ELSE m.quantity END AS delta
    FROM stock_movements m JOIN products p ON p.id = m.product_id
    JOIN stock_locations l ON l.id = COALESCE(m.to_location_id, m.from_location_id)
  ''';

  Future<void> _record(
    String id,
    String kind,
    String? reference,
    String? actorId, {
    List<_Row> movements = const [],
    List<_Row> payments = const [],
    int? total,
    String? saleId,
    String? registerId,
    String? reason,
    MobileRow? credit,
    String? creditId,
    Map<String, Object?> extra = const {},
  }) async {
    final label = switch (kind) {
      'RECEIPT' => 'Réception',
      'SALE' => 'Vente',
      'TRANSFER' => 'Transfert',
      'ADJUSTMENT' => 'Ajustement',
      'DELIVERY' => 'Livraison',
      'CONSIGNMENT' => 'Retour de consigne',
      _ => 'Encaissement',
    };
    final givenReference = reference?.trim() ?? '';
    final number = givenReference.isEmpty ? '$label $id' : givenReference;
    final requiredRole = {'RECEIPT', 'TRANSFER', 'ADJUSTMENT'}.contains(kind)
        ? 'STOCK_KEEPER'
        : 'CASHIER';
    if (_link['role'] != 'OWNER' && _link['role'] != requiredRole &&
        !(kind == 'CONSIGNMENT' && _link['role'] == 'MANAGER')) {
      reason ??=
          'Le compte serveur associé ne peut pas partager cette opération.';
    }
    if (number.runes.length > 240 ||
        movements.length > 500 ||
        payments.length > 50 ||
        (!{'PAYMENT', creditPaymentOperation, 'DELIVERY', 'CONSIGNMENT'}.contains(kind) &&
            movements.isEmpty) ||
        (total != null && total > _maxMinor) ||
        payments.any((p) => (p['amount_minor'] as int) > _maxMinor)) {
      reason ??=
          'La référence, les lignes ou les montants dépassent le format du magasin.';
    }
    final lines = <_Row>[];
    final evidence = <_Row>[];
    for (final row in movements) {
      final sku = row['sku'];
      final location = row['location_code'];
      if (row['product_id'] == null ||
          row['location_id'] == null ||
          row['product_active'] != 1 ||
          row['location_active'] != 1) {
        reason ??=
            'Vérifie le rattachement de $sku à $location dans le catalogue du magasin.';
      }
      if (row['lot_id'] != null || row['serial_id'] != null) {
        reason ??= '$sku à $location est suivi par lot ou numéro de série.';
      }
      final delta = (row['delta'] as num).toDouble();
      final quantity = mobileStockQuantity(delta);
      if (quantity == null) {
        reason ??=
            'La quantité de $sku à $location dépasse la précision du magasin (six décimales).';
      }
      lines.add({
        'product_id': row['product_id'],
        'location_id': row['location_id'],
        'quantity': quantity ?? delta.toString(),
      });
      evidence.add({
        ...lines.last,
        'sku': sku,
        'location_code': location,
      });
    }
    Map<String, Object?>? offlineSale;
    if (reason != null &&
        await MobileStoreScope.of(_db) != MobileStoreScope.standalone) {
      throw StateError(reason);
    }
    if (_requiresQuota && kind == 'SALE') {
      if (reason != null) throw StateError(reason);
      if (registerId == null) {
        throw StateError(
            'Valide cette vente depuis une caisse ouverte pour utiliser son quota.');
      }
      final deviceId = _link['device_id'] as String;
      await StoreOfflineStock.spend(_db, deviceId, registerId, evidence);
      offlineSale = {'device_id': deviceId, 'register_id': registerId};
    }
    await _db.insert('qsm_outgoing_operations', {
      'id': id,
      'store_id': _link['store_id'],
      'server_login': _link['login'],
      'kind': kind,
      'reference': number,
      'actor_user_id': actorId,
      'state': reason == null ? 'PENDING' : 'REVIEW',
      'review_reason': reason,
      'created_at': utcNow(),
      if (_requiresQuota)
        'evidence':
            jsonEncode({'kind': kind, 'stock': evidence, 'payments': payments}),
      'payload': jsonEncode({
        'id': id,
        'kind': kind,
        'reference': number,
        'stock': lines,
        'payments': payments,
        if (total != null) 'total_minor': total,
        if (saleId != null) 'sale_id': saleId,
        if (credit != null) 'credit': credit,
        if (creditId != null) 'credit_id': creditId,
        if (offlineSale != null) 'offline_sale': offlineSale,
        ...extra,
      }),
    });
  }
}
