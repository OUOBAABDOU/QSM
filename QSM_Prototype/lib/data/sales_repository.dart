import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';
import '../models/sale_line_input.dart';
import '../models/sale_tariff.dart';
import 'mobile_store_scope.dart';
import 'money.dart';
import 'operation_transaction.dart';
import 'product_units_repository.dart';
import 'security_repository.dart';
import 'shared_credit_migration.dart';
import 'shared_customers.dart';
import 'stock_ledger.dart';
import 'store_operation_queue.dart';

class SalesRepository {
  SalesRepository(this.db);
  final DatabaseExecutor db;
  final Uuid _uuid = const Uuid();
  String _id() => _uuid.v4();
  String _now() => DateTime.now().toIso8601String();

  Future<String> createCustomer({
    required String code,
    required String name,
    String type = 'INDIVIDUAL',
    String? phone,
    String? email,
    String? address,
    String? taxNumber,
    double creditLimit = 0,
    int? creditLimitMinor,
    String? notes,
    QsmSession? actor,
  }) async {
    if (code.trim().isEmpty ||
        name.trim().isEmpty ||
        !creditLimit.isFinite ||
        creditLimit < 0 ||
        (creditLimitMinor != null &&
            (creditLimitMinor < 0 || creditLimitMinor > 9007199254740991)) ||
        !['INDIVIDUAL', 'COMPANY'].contains(type)) {
      throw ArgumentError('Informations client invalides.');
    }
    final id = _id(), now = _now();
    final fields = <String, Object?>{
      'id': id,
      'customer_code': code.trim(),
      'customer_type': type,
      'name': name.trim(),
      'phone': phone,
      'email': email,
      'address': address,
      'tax_number': taxNumber,
      'credit_limit':
          creditLimitMinor == null ? creditLimit : creditLimitMinor / 100,
      'notes': notes,
      'created_at': now,
      'updated_at': now,
    };
    return inTransaction(db, (txn) async {
      await actor?.check('customers.manage', executor: txn);
      if (await hasSharedCredit(txn)) {
        fields['credit_limit_minor'] =
            creditLimitMinor ?? amountInMinorUnits(creditLimit);
      }
      if (fields.containsKey('credit_limit_minor') &&
          await MobileStoreScope.of(txn) == MobileStoreScope.guest) {
        if (actor == null) {
          throw StateError('Connecte-toi à QSM pour partager ce client.');
        }
        await StoreOperationQueue.recordCustomer(
            txn, SharedCustomers.request(fields), actor.userId);
      } else {
        await txn.insert('customers', fields);
      }
      return id;
    });
  }

  Future<List<Map<String, Object?>>> searchCustomers(String query) {
    final q = '%${query.trim()}%';
    return db.query('customers',
        where:
            'active = 1 AND (name LIKE ? OR customer_code LIKE ? OR phone LIKE ?)',
        whereArgs: [q, q, q],
        orderBy: 'name COLLATE NOCASE');
  }

  Future<String> createDocument({
    String? number,
    required String type,
    required List<SaleLineInput> lines,
    String? customerId,
    String? locationId,
    String? channel,
    SaleTariff? tariff,
    String? paymentMode,
    String? validUntil,
    String? notes,
    String? createdBy,
  }) async {
    final suppliedNumber = number?.trim() ?? '';
    if (lines.isEmpty || !['QUOTE', 'SALE'].contains(type)) {
      throw ArgumentError('Document invalide : type et lignes requis.');
    }
    final saleChannel =
        channel ?? (type == 'SALE' ? tariff?.saleChannel : null);
    if (type == 'SALE' &&
        (locationId == null ||
            !['RETAIL', 'WHOLESALE'].contains(saleChannel) ||
            !['CASH', 'CREDIT'].contains(paymentMode))) {
      throw ArgumentError(
          'Une vente exige un emplacement, un canal et un mode de paiement.');
    }
    if (lines.any((l) =>
        !l.quantity.isFinite ||
        l.quantity <= 0 ||
        !l.unitPrice.isFinite ||
        l.unitPrice < 0 ||
        !l.discountRate.isFinite ||
        l.discountRate < 0 ||
        l.discountRate > 100 ||
        !l.taxRate.isFinite ||
        l.taxRate < 0 ||
        l.taxRate > 100)) {
      throw ArgumentError('Quantité, prix, remise ou taxe invalide.');
    }

    final id = _id(), now = _now();
    await inTransaction(db, (txn) async {
      final documentNumber = suppliedNumber.isEmpty
          ? await nextOperationNumber(txn,
              prefix: type == 'SALE' ? 'VTE' : 'DEV',
              table: 'sales_documents',
              column: 'document_number')
          : suppliedNumber;
      final units = ProductUnitsRepository(txn);
      var subtotal = 0, discounts = 0, taxes = 0;
      final prepared = <Map<String, Object?>>[];
      for (final line in lines) {
        final stock = await units.forLine(
          productId: line.productId,
          quantity: line.quantity,
          unitPrice: line.unitPrice,
          conversionId: line.conversionId,
        );
        final base = amountInMinorUnits(line.quantity * line.unitPrice);
        final discount = (base * line.discountRate / 100).round();
        final taxable = base - discount;
        final tax = (taxable * line.taxRate / 100).round();
        subtotal += base;
        discounts += discount;
        taxes += tax;
        prepared.add({
          'id': _id(),
          'document_id': id,
          'product_id': line.productId,
          'quantity': stock.quantity,
          'unit_price': stock.unitPrice,
          'discount_rate': line.discountRate,
          'tax_rate': line.taxRate,
          'line_subtotal': base / 100,
          'line_discount': discount / 100,
          'line_tax': tax / 100,
          'line_total': (taxable + tax) / 100,
          ...stock.snapshot,
        });
      }
      final total = subtotal - discounts + taxes;
      amountInMinorUnits(total / 100);
      if (customerId != null) {
        final customer = await txn.query('customers',
            columns: ['id'],
            where: 'id = ? AND active = 1',
            whereArgs: [customerId],
            limit: 1);
        if (customer.isEmpty)
          throw StateError('Client introuvable ou inactif.');
      }
      await txn.insert('sales_documents', {
        'id': id,
        'document_number': documentNumber,
        'document_type': type,
        'sale_channel': saleChannel,
        if (tariff != null) 'pricing_tier': tariff.code,
        'payment_mode': paymentMode,
        'customer_id': customerId,
        'location_id': locationId,
        'document_date': now,
        'valid_until': validUntil,
        'status': 'DRAFT',
        'subtotal': subtotal / 100,
        'discount_total': discounts / 100,
        'tax_total': taxes / 100,
        'grand_total': total / 100,
        'notes': notes,
        'created_by': createdBy,
        'created_at': now,
        'updated_at': now,
      });
      for (final line in prepared) {
        await txn.insert('sales_document_lines', line);
      }
    });
    return id;
  }

  static const _reservationForSale =
      'sale_line_id IN (SELECT id FROM sales_document_lines WHERE document_id = ?)';

  Future<void> reserveStock(String documentId, {QsmSession? actor}) =>
      inTransaction(db, (txn) async {
        await actor?.check('sales.create', executor: txn);
        await MobileStoreScope.requireStandaloneStock(
            txn, 'La réservation d’un devis');
        final doc = await _draftSale(txn, documentId);
        final existing = await txn.query('sale_stock_reservations',
            columns: ['id'],
            where: _reservationForSale,
            whereArgs: [documentId],
            limit: 1);
        if (existing.isNotEmpty) return;

        final locationId = doc['location_id'] as String;
        final lines = await _saleLines(txn, documentId);
        for (final line in lines) {
          final parts = await StockLedger.allocate(txn,
              productId: line['product_id'] as String,
              locationId: locationId,
              quantity: (line['quantity'] as num).toDouble());
          for (final part in parts) {
            await txn.insert('sale_stock_reservations', {
              'id': _id(),
              'sale_line_id': line['id'],
              'lot_id': part.lotId,
              'serial_id': part.serialId,
              'quantity': part.quantity,
            });
          }
        }
        await _auditReservation(txn, 'SALE_STOCK_RESERVED', doc, actor,
            details: {
              'lines': [
                for (final line in lines)
                  {
                    'line_id': line['id'],
                    'product_id': line['product_id'],
                    'quantity': line['quantity'],
                  }
              ]
            });
      });

  Future<void> releaseStock(String documentId, {QsmSession? actor}) =>
      inTransaction(db, (txn) async {
        await actor?.check('sales.create', executor: txn);
        final doc = await _draftSale(txn, documentId);
        final removed = await txn.delete('sale_stock_reservations',
            where: _reservationForSale, whereArgs: [documentId]);
        if (removed > 0) {
          await _auditReservation(txn, 'SALE_STOCK_RELEASED', doc, actor);
        }
      });

  Future<void> validateSale(String documentId,
      {QsmSession? actor, bool share = true}) async {
    final now = _now();
    await inTransaction(db, (txn) async {
      await actor?.check('sales.create', executor: txn);
      final doc = await _draftSale(txn, documentId);
      final locationId = doc['location_id'] as String;
      final lines = await _saleLines(txn, documentId);
      final reservations = <String, List<Map<String, Object?>>>{};
      for (final row in await txn.query('sale_stock_reservations',
          where: _reservationForSale,
          whereArgs: [documentId],
          orderBy: 'rowid')) {
        reservations
            .putIfAbsent(row['sale_line_id'] as String, () => [])
            .add(row);
      }

      for (final line in lines) {
        final number = doc['document_number'] as String;
        if (reservations.isEmpty) {
          await _withdrawSaleLine(txn, line, locationId, number);
          continue;
        }
        final parts = reservations[line['id']] ?? const [];
        final total = parts.fold<double>(
            0, (sum, part) => sum + (part['quantity'] as num));
        final quantity = line['quantity'] as num;
        if ((total - quantity).abs() > quantity * 1e-12) {
          throw StateError(
              'Réservation incomplète. Libère le stock, puis réserve la vente de nouveau.');
        }
        for (final part in parts) {
          await txn.delete('sale_stock_reservations',
              where: 'id = ?', whereArgs: [part['id']]);
          await _withdrawSaleLine(txn, line, locationId, number,
              reservation: part);
        }
      }
      // Capture the catalog cost at validation time. Older sales and products
      // without a recorded cost remain unknown for margin reporting.
      await txn.execute('''
        UPDATE sales_document_lines
        SET unit_cost_at_sale = (
          SELECT CASE WHEN p.purchase_price > 0 THEN p.purchase_price ELSE NULL END
          FROM products p WHERE p.id = sales_document_lines.product_id
        )
        WHERE document_id = ?
      ''', [documentId]);
      await txn.update(
          'sales_documents',
          {
            'status': 'VALIDATED',
            'validated_at': now,
            'updated_at': now,
          },
          where: 'id = ?',
          whereArgs: [documentId]);
      if (reservations.isNotEmpty) {
        await _auditReservation(txn, 'SALE_STOCK_CONSUMED', doc, actor);
      }
      if (share) {
        await StoreOperationQueue.recordSale(txn, documentId, actor?.userId);
      }
    });
  }

  Future<Map<String, Object?>> _draftSale(
      Transaction txn, String documentId) async {
    final docs = await txn.query('sales_documents',
        where: "id = ? AND document_type = 'SALE' AND status = 'DRAFT'",
        whereArgs: [documentId],
        limit: 1);
    if (docs.isEmpty) throw StateError('Vente introuvable ou déjà traitée.');
    return docs.single;
  }

  Future<List<Map<String, Object?>>> _saleLines(
      Transaction txn, String documentId) async {
    final lines = await txn.query('sales_document_lines',
        where: 'document_id = ?', whereArgs: [documentId], orderBy: 'rowid');
    if (lines.isEmpty) throw StateError('La vente ne contient aucune ligne.');
    return lines;
  }

  Future<void> _withdrawSaleLine(Transaction txn, Map<String, Object?> line,
          String location, String number,
          {Map<String, Object?>? reservation}) =>
      StockLedger.withdraw(txn,
          productId: line['product_id'] as String,
          locationId: location,
          quantity: ((reservation ?? line)['quantity'] as num).toDouble(),
          movement: 'ISSUE',
          serialStatus: 'SOLD',
          lineId: line['id'] as String,
          reference: number,
          note: 'Validation de vente',
          selectLot: reservation != null,
          lotId: reservation?['lot_id'] as String?,
          selectSerial: reservation != null,
          serialId: reservation?['serial_id'] as String?);

  Future<void> _auditReservation(Transaction txn, String action,
          Map<String, Object?> doc, QsmSession? actor,
          {Map<String, Object?> details = const {}}) =>
      appendAudit(txn,
          action: action,
          entity: 'sale',
          id: doc['id'] as String,
          actorId: actor?.userId,
          deviceId: actor?.deviceId,
          details: {'location_id': doc['location_id'], ...details});

  Future<String> convertQuoteToSale({
    required String quoteId,
    String? saleNumber,
    required String locationId,
    String? channel,
    required String paymentMode,
  }) async {
    if (!['CASH', 'CREDIT'].contains(paymentMode)) {
      throw ArgumentError('Mode de paiement invalide.');
    }
    return inTransaction(db, (txn) async {
      final docs = await txn.query('sales_documents',
          where: "id = ? AND document_type = 'QUOTE' AND status = 'DRAFT'",
          whereArgs: [quoteId],
          limit: 1);
      if (docs.isEmpty) throw StateError('Devis introuvable ou déjà converti.');
      final quote = docs.first;
      final tariff = SaleTariff.fromCode(quote['pricing_tier']);
      final saleChannel = channel ?? tariff?.saleChannel;
      if (!['RETAIL', 'WHOLESALE'].contains(saleChannel)) {
        throw ArgumentError('Canal de vente invalide.');
      }
      final sourceLines = await txn.query('sales_document_lines',
          where: 'document_id = ?', whereArgs: [quoteId]);
      final documentNumber = saleNumber?.trim().isNotEmpty == true
          ? saleNumber!.trim()
          : await nextOperationNumber(txn,
              prefix: 'VTE',
              table: 'sales_documents',
              column: 'document_number');
      final saleId = _id(), now = _now();
      await txn.insert('sales_documents', {
        'id': saleId,
        'document_number': documentNumber,
        'document_type': 'SALE',
        'sale_channel': saleChannel,
        if (tariff != null) 'pricing_tier': tariff.code,
        'payment_mode': paymentMode,
        'customer_id': quote['customer_id'],
        'location_id': locationId,
        'document_date': now,
        'status': 'DRAFT',
        'subtotal': quote['subtotal'],
        'discount_total': quote['discount_total'],
        'tax_total': quote['tax_total'],
        'grand_total': quote['grand_total'],
        'notes': quote['notes'],
        'created_at': now,
        'updated_at': now,
      });
      for (final line in sourceLines) {
        await txn.insert('sales_document_lines', {
          ...line,
          'id': _id(),
          'document_id': saleId,
        });
      }
      await txn.insert('document_relations', {
        'id': _id(),
        'source_document_id': quoteId,
        'target_document_id': saleId,
        'relation_type': 'QUOTE_TO_SALE',
        'created_at': now,
      });
      await txn.update(
          'sales_documents',
          {
            'status': 'CONVERTED',
            'updated_at': now,
          },
          where: 'id = ?',
          whereArgs: [quoteId]);
      return saleId;
    });
  }

  Future<List<Map<String, Object?>>> listDocuments(
      {String? type, String? status}) async {
    final filters = <String>[], args = <Object?>[];
    if (type != null) {
      filters.add('d.document_type = ?');
      args.add(type);
    }
    if (status != null) {
      filters.add('d.status = ?');
      args.add(status);
    }
    final where = filters.isEmpty ? '' : 'WHERE ${filters.join(' AND ')}';
    final sharedCredit = await hasSharedCredit(db);
    return db.rawQuery('''
      SELECT d.*, c.name AS customer_name, l.name AS location_name,
        EXISTS (
          SELECT 1 FROM sales_document_lines sl
          JOIN sale_stock_reservations r ON r.sale_line_id = sl.id
          WHERE sl.document_id = d.id
        ) AS stock_reserved
        ${sharedCredit ? ', o.state AS credit_state, o.review_reason AS credit_issue' : ''}
      FROM sales_documents d
      LEFT JOIN customers c ON c.id = d.customer_id
      LEFT JOIN stock_locations l ON l.id = d.location_id
      ${sharedCredit ? 'LEFT JOIN qsm_credit_submissions cs ON cs.id = d.id LEFT JOIN qsm_outgoing_operations o ON o.id = cs.id' : ''}
      $where ORDER BY d.document_date DESC
    ''', args);
  }

  Future<List<Map<String, Object?>>> documentLines(String documentId) =>
      db.rawQuery('''
        SELECT sl.*, p.sku, p.name AS product_name, p.unit
        FROM sales_document_lines sl JOIN products p ON p.id = sl.product_id
        WHERE sl.document_id = ?
      ''', [documentId]);
}
