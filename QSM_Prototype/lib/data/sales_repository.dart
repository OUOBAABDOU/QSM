import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';
import '../models/sale_line_input.dart';
import 'money.dart';
import 'operation_transaction.dart';
import 'stock_ledger.dart';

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
    String? notes,
  }) async {
    if (code.trim().isEmpty ||
        name.trim().isEmpty ||
        !creditLimit.isFinite ||
        creditLimit < 0 ||
        !['INDIVIDUAL', 'COMPANY'].contains(type)) {
      throw ArgumentError('Informations client invalides.');
    }
    final id = _id(), now = _now();
    await db.insert('customers', {
      'id': id,
      'customer_code': code.trim(),
      'customer_type': type,
      'name': name.trim(),
      'phone': phone,
      'email': email,
      'address': address,
      'tax_number': taxNumber,
      'credit_limit': creditLimit,
      'notes': notes,
      'created_at': now,
      'updated_at': now,
    });
    return id;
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
    required String number,
    required String type,
    required List<SaleLineInput> lines,
    String? customerId,
    String? locationId,
    String? channel,
    String? paymentMode,
    String? validUntil,
    String? notes,
    String? createdBy,
  }) async {
    if (number.trim().isEmpty ||
        lines.isEmpty ||
        !['QUOTE', 'SALE'].contains(type)) {
      throw ArgumentError('Document invalide : numéro, type et lignes requis.');
    }
    if (type == 'SALE' &&
        (locationId == null ||
            !['RETAIL', 'WHOLESALE'].contains(channel) ||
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
    var subtotal = 0, discounts = 0, taxes = 0;
    final prepared = <Map<String, Object?>>[];
    for (final l in lines) {
      final base = amountInMinorUnits(l.quantity * l.unitPrice);
      final discount = (base * l.discountRate / 100).round();
      final taxable = base - discount;
      final tax = (taxable * l.taxRate / 100).round();
      final lineTotal = taxable + tax;
      subtotal += base;
      discounts += discount;
      taxes += tax;
      prepared.add({
        'id': _id(),
        'document_id': id,
        'product_id': l.productId,
        'quantity': l.quantity,
        'unit_price': l.unitPrice,
        'discount_rate': l.discountRate,
        'tax_rate': l.taxRate,
        'line_subtotal': base / 100,
        'line_discount': discount / 100,
        'line_tax': tax / 100,
        'line_total': lineTotal / 100,
      });
    }
    final total = subtotal - discounts + taxes;
    amountInMinorUnits(total / 100);

    await inTransaction(db, (txn) async {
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
        'document_number': number.trim(),
        'document_type': type,
        'sale_channel': channel,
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

  Future<void> validateSale(String documentId) async {
    final now = _now();
    await inTransaction(db, (txn) async {
      final docs = await txn.query('sales_documents',
          where: "id = ? AND document_type = 'SALE' AND status = 'DRAFT'",
          whereArgs: [documentId],
          limit: 1);
      if (docs.isEmpty) throw StateError('Vente introuvable ou déjà traitée.');
      final doc = docs.first;
      final locationId = doc['location_id'] as String;
      final locations = await txn.query('stock_locations',
          columns: ['id'],
          where: 'id = ? AND active = 1',
          whereArgs: [locationId],
          limit: 1);
      if (locations.isEmpty)
        throw StateError('Emplacement de stock introuvable ou inactif.');
      final lines = await txn.query('sales_document_lines',
          where: 'document_id = ?', whereArgs: [documentId]);
      if (lines.isEmpty) throw StateError('La vente ne contient aucune ligne.');

      for (final line in lines) {
        await StockLedger.withdraw(txn,
            productId: line['product_id'] as String,
            locationId: locationId,
            quantity: (line['quantity'] as num).toDouble(),
            movement: 'ISSUE',
            serialStatus: 'SOLD',
            lineId: line['id'] as String,
            reference: doc['document_number'] as String,
            note: 'Validation de vente');
      }
      await txn.update(
          'sales_documents',
          {
            'status': 'VALIDATED',
            'validated_at': now,
            'updated_at': now,
          },
          where: 'id = ?',
          whereArgs: [documentId]);
    });
  }

  Future<String> convertQuoteToSale({
    required String quoteId,
    required String saleNumber,
    required String locationId,
    required String channel,
    required String paymentMode,
  }) async {
    if (saleNumber.trim().isEmpty ||
        !['RETAIL', 'WHOLESALE'].contains(channel) ||
        !['CASH', 'CREDIT'].contains(paymentMode)) {
      throw ArgumentError('Canal ou mode de paiement invalide.');
    }
    return inTransaction(db, (txn) async {
      final docs = await txn.query('sales_documents',
          where: "id = ? AND document_type = 'QUOTE' AND status = 'DRAFT'",
          whereArgs: [quoteId],
          limit: 1);
      if (docs.isEmpty) throw StateError('Devis introuvable ou déjà converti.');
      final quote = docs.first;
      final sourceLines = await txn.query('sales_document_lines',
          where: 'document_id = ?', whereArgs: [quoteId]);
      final saleId = _id(), now = _now();
      await txn.insert('sales_documents', {
        'id': saleId,
        'document_number': saleNumber.trim(),
        'document_type': 'SALE',
        'sale_channel': channel,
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
          'id': _id(),
          'document_id': saleId,
          'product_id': line['product_id'],
          'quantity': line['quantity'],
          'unit_price': line['unit_price'],
          'discount_rate': line['discount_rate'],
          'tax_rate': line['tax_rate'],
          'line_subtotal': line['line_subtotal'],
          'line_discount': line['line_discount'],
          'line_tax': line['line_tax'],
          'line_total': line['line_total'],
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
    return db.rawQuery('''
      SELECT d.*, c.name AS customer_name, l.name AS location_name
      FROM sales_documents d
      LEFT JOIN customers c ON c.id = d.customer_id
      LEFT JOIN stock_locations l ON l.id = d.location_id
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
