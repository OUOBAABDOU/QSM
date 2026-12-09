import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../models/supplier_invoice_line_input.dart';
import 'money.dart';
import 'operation_transaction.dart';
import 'purchase_audit.dart';
import 'security_repository.dart';

class SupplierBillingRepository {
  SupplierBillingRepository(this.db);
  final Database db;
  final _uuid = const Uuid();

  Future<String> createInvoice({
    required String invoiceNumber,
    required String supplierId,
    String? purchaseOrderId,
    required String invoiceDate,
    String? dueDate,
    required List<SupplierInvoiceLineInput> lines,
    String? notes,
  }) async {
    if (invoiceNumber.trim().isEmpty ||
        lines.isEmpty ||
        DateTime.tryParse(invoiceDate) == null ||
        (dueDate != null && DateTime.tryParse(dueDate) == null)) {
      throw ArgumentError(
          'Le numéro, la date et les lignes de facture sont obligatoires. Vérifier les dates.');
    }
    final id = _uuid.v4();
    final prepared = <Map<String, Object?>>[];
    var subtotal = 0;
    var taxes = 0;
    for (final line in lines) {
      if (line.description.trim().isEmpty ||
          !line.quantity.isFinite ||
          line.quantity <= 0 ||
          !line.unitPrice.isFinite ||
          line.unitPrice < 0 ||
          !line.taxRate.isFinite ||
          line.taxRate < 0 ||
          line.taxRate > 100) {
        throw ArgumentError('Ligne de facture invalide.');
      }
      final base = amountInMinorUnits(line.quantity * line.unitPrice);
      final tax = (base * line.taxRate / 100).round();
      subtotal += base;
      taxes += tax;
      amountInMinorUnits((subtotal + taxes) / 100);
      prepared.add({
        'id': _uuid.v4(),
        'invoice_id': id,
        'product_id': line.productId,
        'description': line.description.trim(),
        'quantity': line.quantity,
        'unit_price': line.unitPrice,
        'tax_rate': line.taxRate,
        'subtotal_minor': base,
        'tax_minor': tax,
      });
    }

    await db.transaction((txn) async {
      final suppliers = await txn.query('suppliers',
          columns: ['id'],
          where: 'id = ? AND active = 1',
          whereArgs: [supplierId],
          limit: 1);
      if (suppliers.isEmpty)
        throw StateError('Fournisseur introuvable ou inactif.');
      if (purchaseOrderId != null) {
        final orders = await txn.query('purchase_orders',
            columns: ['id'],
            where: "id = ? AND supplier_id = ? AND status != 'CANCELLED'",
            whereArgs: [purchaseOrderId, supplierId],
            limit: 1);
        if (orders.isEmpty)
          throw StateError(
              'La commande ne correspond pas au fournisseur ou est annulée.');
      }
      await txn.insert('supplier_invoices', {
        'id': id,
        'supplier_id': supplierId,
        'purchase_order_id': purchaseOrderId,
        'invoice_number': invoiceNumber.trim(),
        'invoice_date': invoiceDate,
        'due_date': dueDate,
        'notes': notes,
        'status': subtotal + taxes == 0 ? 'PAID' : 'VALIDATED',
        'subtotal_minor': subtotal,
        'tax_minor': taxes,
        'total_minor': subtotal + taxes,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      });
      for (final line in prepared) {
        await txn.insert('supplier_invoice_lines', line);
      }
      await recordPurchaseEvent(txn, 'SUPPLIER_INVOICE', id, 'VALIDATED',
          details: invoiceNumber.trim());
    });
    return id;
  }

  Future<List<Map<String, Object?>>> _invoices(DatabaseExecutor executor,
          {String? invoiceId}) =>
      executor.rawQuery('''
        SELECT i.*, s.name AS supplier_name, po.order_number,
          i.total_minor - COALESCE((SELECT SUM(p.amount_minor)
            FROM supplier_payments p WHERE p.invoice_id = i.id), 0) AS remaining_minor
        FROM supplier_invoices i JOIN suppliers s ON s.id = i.supplier_id
        LEFT JOIN purchase_orders po ON po.id = i.purchase_order_id
        WHERE (? IS NULL OR i.id = ?)
        ORDER BY i.invoice_date DESC, i.created_at DESC
      ''', [invoiceId, invoiceId]);

  Future<List<Map<String, Object?>>> invoices() => _invoices(db);

  Future<List<Map<String, Object?>>> lines(String invoiceId) =>
      db.query('supplier_invoice_lines',
          where: 'invoice_id = ?', whereArgs: [invoiceId]);

  Future<List<Map<String, Object?>>> payments(String invoiceId) =>
      db.query('supplier_payments',
          where: 'invoice_id = ?',
          whereArgs: [invoiceId],
          orderBy: 'paid_at DESC');

  Future<void> recordPayment({
    required String invoiceId,
    required int amountMinor,
    required String paymentMethod,
    String? reference,
    String? notes,
    QsmSession? actor,
    String? operationKey,
  }) async {
    if (amountMinor <= 0 || !paymentMethods.containsKey(paymentMethod)) {
      throw ArgumentError('Montant ou mode de règlement invalide.');
    }
    await db.transaction((txn) async {
      await actor?.check('purchases.manage', executor: txn);
      Future<String> post() async {
        final invoices = await _invoices(txn, invoiceId: invoiceId);
        if (invoices.isEmpty || invoices.single['status'] == 'CANCELLED') {
          throw StateError('Facture fournisseur introuvable ou annulée.');
        }
        final remaining = invoices.single['remaining_minor'] as int;
        if (amountMinor > remaining)
          throw StateError('Le règlement dépasse le solde de la facture.');
        final id = _uuid.v4();
        await txn.insert('supplier_payments', {
          'id': id,
          'invoice_id': invoiceId,
          'amount_minor': amountMinor,
          'payment_method': paymentMethod,
          'reference': reference,
          'notes': notes,
          'recorded_by': actor?.userId,
          'paid_at': DateTime.now().toUtc().toIso8601String(),
        });
        await txn.update('supplier_invoices',
            {'status': amountMinor == remaining ? 'PAID' : 'PARTIALLY_PAID'},
            where: 'id = ?', whereArgs: [invoiceId]);
        await recordPurchaseEvent(
            txn, 'SUPPLIER_INVOICE', invoiceId, 'PAYMENT_RECORDED',
            details: formatAmount(amountMinor), actorId: actor?.userId);
        await actor?.audit(
            txn, 'SUPPLIER_PAYMENT_POSTED', 'supplier_payment', id,
            details: {'invoice': invoiceId, 'amount': amountMinor});
        return id;
      }

      if (operationKey == null) {
        await post();
      } else {
        await once(
            txn,
            'supplier.payment',
            operationKey,
            [invoiceId, amountMinor, paymentMethod, reference, notes],
            actor?.userId,
            post);
      }
    });
  }

  Future<List<Map<String, Object?>>> supplierBalances() => db.rawQuery('''
    SELECT s.id, s.name,
      SUM(i.total_minor - COALESCE((SELECT SUM(p.amount_minor)
        FROM supplier_payments p WHERE p.invoice_id = i.id), 0)) AS balance_minor
    FROM suppliers s JOIN supplier_invoices i ON i.supplier_id = s.id
    WHERE i.status != 'CANCELLED'
    GROUP BY s.id ORDER BY s.name
  ''');
}
