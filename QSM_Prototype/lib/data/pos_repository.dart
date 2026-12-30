import 'dart:math';

import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../models/cash_payment_input.dart';
import 'cash_repository.dart';
import 'contacts_repository.dart';
import 'mobile_store_scope.dart';
import 'money.dart';
import 'operation_transaction.dart';
import 'sales_repository.dart';
import 'security_repository.dart';
import 'shared_credit_ledger.dart';
import 'shared_credit_migration.dart';
import 'shared_credit_submissions.dart';
import 'stock_ledger.dart';
import 'store_operation_queue.dart';

class PosTender {
  const PosTender(this.method, this.amount,
      {this.cashReceived, this.reference});
  final String method;
  final int amount;
  final int? cashReceived;
  final String? reference;
}

class PosRepository {
  PosRepository(this.session);
  final QsmSession session;
  Database get _db => session.repository.db;

  Future<List<Map<String, Object?>>> openSessions(
      {bool forReturn = false}) async {
    await session.check(forReturn ? 'sales.return' : 'sales.create');
    return _db.rawQuery('''
      SELECT s.id, s.cash_register_id, r.name, r.location_id
      FROM cash_sessions s JOIN cash_registers r ON r.id = s.cash_register_id
      WHERE s.status = 'open' AND r.is_active = 1 ORDER BY r.name
    ''');
  }

  Future<Map<String, Object?>> _register(
      DatabaseExecutor db, String cashSession, String location) async {
    final rows = await db.rawQuery('''
      SELECT s.cash_register_id FROM cash_sessions s JOIN cash_registers r ON r.id = s.cash_register_id
      WHERE s.id = ? AND s.status = 'open' AND r.is_active = 1
        AND (r.location_id IS NULL OR r.location_id = ?)
    ''', [cashSession, location]);
    if (rows.isEmpty)
      throw StateError('Sélectionner une caisse ouverte pour cet emplacement.');
    return rows.single;
  }

  Future<int> finalize(
      String sale, String cashSession, List<PosTender> tenders, String key,
      {String? dueOn}) async {
    final due = creditDueOn(dueOn);
    var change = 0, paid = 0;
    var awaitingHost = false;
    for (final tender in tenders) {
      if (!paymentMethods.containsKey(tender.method) || tender.amount <= 0) {
        throw ArgumentError('Montant ou moyen de règlement invalide.');
      }
      final received = tender.cashReceived;
      if (received != null) {
        if (tender.method != 'cash' || received < tender.amount) {
          throw ArgumentError(
              'Les espèces reçues doivent couvrir le montant appliqué.');
        }
        change += received - tender.amount;
      }
      paid += tender.amount;
    }
    await _db.transaction((txn) async {
      await session.check('sales.create', executor: txn);
      await session.check('cash.manage', executor: txn);
      await once(
          txn,
          'pos.post',
          key,
          [
            sale,
            cashSession,
            tenders
                .map((t) => [t.method, t.amount, t.cashReceived, t.reference])
                .toList(),
            if (due != null) due,
          ],
          session.userId, () async {
        final rows = await txn.query('sales_documents',
            where: "id = ? AND status = 'DRAFT' AND document_type = 'SALE'",
            whereArgs: [sale]);
        if (rows.isEmpty)
          throw StateError('Vente en brouillon introuvable ou déjà traitée.');
        final doc = rows.single;
        final register =
            await _register(txn, cashSession, doc['location_id'] as String);
        final total = amountInMinorUnits(doc['grand_total'] as num);
        if (paid > total)
          throw StateError(
              'Les règlements appliqués dépassent le total de la vente.');
        final discount = amountInMinorUnits(doc['discount_total'] as num);
        final settings = await txn.query('qsm_settings',
            columns: ['value'], where: "key = 'pos_discount_limit_minor'");
        final limit = settings.isEmpty
            ? 0
            : int.parse(settings.single['value'] as String);
        if (discount > limit)
          await session.check('sales.approve_discount', executor: txn);
        final remaining = total - paid;
        if (remaining > 0) {
          final customer = doc['customer_id'] as String?;
          if (doc['payment_mode'] != 'CREDIT' || customer == null) {
            throw StateError(
                'Règlement complet requis, ou vente à crédit avec client identifié.');
          }
          await session.check('sales.credit', executor: txn);
          final scope = await MobileStoreScope.of(txn);
          if (scope != MobileStoreScope.standalone &&
              await hasSharedCredit(txn)) {
            final uuid = const Uuid();
            await SharedCreditSubmissions.sale(
              txn,
              session,
              document: doc,
              cashSession: cashSession,
              register: register['cash_register_id'] as String,
              scope: scope,
              dueOn: due,
              tenders: [
                for (final tender in tenders)
                  {
                    'id': uuid.v4(),
                    'method': tender.method,
                    'amount_minor': tender.amount,
                    'reference': tender.reference,
                  },
              ],
            );
            awaitingHost = scope == MobileStoreScope.guest;
            return sale;
          }
          final customers = await txn.query('customers',
              where: 'id = ? AND active = 1', whereArgs: [customer]);
          if (customers.isEmpty)
            throw StateError('Client introuvable ou inactif.');
          final customerRow = customers.single;
          final ceiling = customerRow['credit_limit_minor'] as int? ??
              amountInMinorUnits(customerRow['credit_limit'] as num);
          if (ceiling > 0) {
            final statement = await ContactsRepository.statementSource(txn);
            final balances = await txn.rawQuery('''
                SELECT COALESCE(SUM(amount),0) AS balance FROM ($statement)
                WHERE party_id = ? AND role = 'CUSTOMER'
              ''', [customerRow['party_id']]);
            if ((balances.single['balance'] as int) + remaining > ceiling) {
              throw StateError(
                  'Le plafond de crédit du client serait dépassé.');
            }
          }
        }
        await SalesRepository(txn)
            .validateSale(sale, actor: session, share: false);
        await txn.update(
            'sales_documents',
            {
              'cash_session_id': cashSession,
              'created_by': doc['created_by'] ?? session.userId,
              if (due != null && remaining > 0 && await hasSharedCredit(txn))
                'credit_due_on': due,
            },
            where: 'id = ?',
            whereArgs: [sale]);
        final cash = CashRepository(txn);
        for (final tender in tenders) {
          await cash.recordPayment(
              CashPaymentInput(
                cashRegisterId: register['cash_register_id'] as String,
                sessionId: cashSession,
                saleId: sale,
                paymentMethod: tender.method,
                amountMinor: tender.amount,
                reference: tender.reference,
              ),
              createdBy: session.userId,
              partOfPosSale: true);
        }
        await StoreOperationQueue.recordSale(txn, sale, session.userId,
            registerId: register['cash_register_id'] as String);
        await session.audit(txn, 'POS_SALE_POSTED', 'sale', sale, details: {
          'cash_session': cashSession,
          'paid': paid,
          'credit': remaining,
          'change': change
        });
        return sale;
      });
    });
    return awaitingHost ? 0 : change;
  }

  Future<List<Map<String, Object?>>> returns(String sale) async {
    await session.check('sales.read');
    return _db.rawQuery('''
      SELECT r.*, p.name AS product_name FROM sale_returns r
      JOIN sales_document_lines sl ON sl.id = r.sale_line_id
      JOIN products p ON p.id = sl.product_id WHERE sl.document_id = ? ORDER BY r.created_at DESC
    ''', [sale]);
  }

  Future<List<Map<String, Object?>>> portions(String line) async {
    await session.check('sales.return');
    return _portions(_db, line);
  }

  Future<List<Map<String, Object?>>> _portions(
      DatabaseExecutor db, String line) async {
    final rows = await db.rawQuery('''
      SELECT m.lot_id, m.serial_id, l.lot_number, s.serial_number, SUM(m.quantity) - COALESCE((
        SELECT SUM(r.quantity) FROM sale_returns r WHERE r.sale_line_id = ?
          AND r.lot_id IS m.lot_id AND r.serial_id IS m.serial_id),0) AS remaining
      FROM stock_movements m LEFT JOIN stock_lots l ON l.id = m.lot_id
      LEFT JOIN stock_serial_numbers s ON s.id = m.serial_id
      WHERE m.source_line_id = ? AND m.movement_type = 'ISSUE'
      GROUP BY m.lot_id, m.serial_id
    ''', [line, line]);
    if (rows.isNotEmpty)
      return rows.where((row) => (row['remaining'] as num) > 0).toList();
    return db.rawQuery('''
      SELECT NULL AS lot_id, NULL AS serial_id, sl.quantity - COALESCE((
        SELECT SUM(r.quantity) FROM sale_returns r WHERE r.sale_line_id = sl.id),0) AS remaining
      FROM sales_document_lines sl WHERE sl.id = ?
    ''', [line]);
  }

  Future<String> customerReturn({
    String? number,
    required String lineId,
    required double quantity,
    required String disposition,
    required String reason,
    required String method,
    required String key,
    String? cashSession,
    String? lotId,
    String? serialId,
  }) =>
      _db.transaction((txn) async {
        await session.check('sales.return', executor: txn);
        await MobileStoreScope.requireStandaloneStock(txn, 'Le retour client');
        return once(
            txn,
            'pos.return',
            key,
            [
              number,
              lineId,
              quantity,
              disposition,
              reason,
              method,
              cashSession,
              lotId,
              serialId
            ],
            session.userId, () async {
          if (reason.trim().isEmpty ||
              !quantity.isFinite ||
              quantity <= 0 ||
              !{'RESTOCK', 'DAMAGED', 'QUARANTINE'}.contains(disposition) ||
              !paymentMethods.containsKey(method)) {
            throw ArgumentError(
                'Quantité, état et motif du retour obligatoires.');
          }
          final lines = await txn.rawQuery('''
        SELECT sl.*, d.location_id, d.customer_id, d.grand_total
        FROM sales_document_lines sl JOIN sales_documents d ON d.id = sl.document_id
        WHERE sl.id = ? AND d.status = 'VALIDATED' AND d.document_type = 'SALE'
      ''', [lineId]);
          if (lines.isEmpty)
            throw StateError('Sélectionner une ligne de vente validée.');
          final line = lines.single;
          final returnNumber = number?.trim().isNotEmpty == true
              ? number!.trim()
              : await nextOperationNumber(txn,
                  prefix: 'RET', table: 'sale_returns', column: 'number');
          final sale = line['document_id'] as String;
          final location = line['location_id'] as String;
          final portions = (await _portions(txn, lineId)).where(
              (row) => row['lot_id'] == lotId && row['serial_id'] == serialId);
          if (portions.isEmpty || (serialId != null && quantity != 1))
            throw StateError('Lot ou numéro de série invalide.');
          final available = (portions.single['remaining'] as num).toDouble();
          if (available <= 0 || quantity - available > available * 1e-12)
            throw StateError('Quantité de retour excessive.');
          final posted = min(available, quantity);
          final sums = (await txn.rawQuery('''
        SELECT COALESCE(SUM(r.credit_minor),0) AS sale_credit,
          COALESCE(SUM(CASE WHEN r.sale_line_id = ? THEN r.credit_minor ELSE 0 END),0) AS line_credit,
          COALESCE(SUM(CASE WHEN r.sale_line_id = ? THEN r.quantity ELSE 0 END),0) AS line_quantity
        FROM sale_returns r JOIN sales_document_lines l ON l.id = r.sale_line_id WHERE l.document_id = ?
      ''', [lineId, lineId, sale])).single;
          final sold = (line['quantity'] as num).toDouble();
          final lineTotal = amountInMinorUnits(line['line_total'] as num);
          final newQuantity = (sums['line_quantity'] as num) + posted;
          final credit =
              min(lineTotal, (lineTotal * newQuantity / sold).round()) -
                  (sums['line_credit'] as int);
          final paid = (await txn.rawQuery('''
        SELECT COALESCE(SUM(CASE transaction_type WHEN 'payment' THEN amount_minor
          WHEN 'refund' THEN -amount_minor ELSE 0 END),0) AS paid FROM cash_transactions WHERE sale_id = ?
      ''', [sale])).single['paid'] as int;
          final dueAfterCredit =
              amountInMinorUnits(line['grand_total'] as num) -
                  (sums['sale_credit'] as int) -
                  credit;
          final refund = (paid - dueAfterCredit).clamp(0, credit);
          final id = const Uuid().v4();
          if (refund > 0) {
            await session.check('cash.manage', executor: txn);
            if (cashSession == null)
              throw StateError(
                  'Une session de caisse ouverte est nécessaire au remboursement.');
            final register = await _register(txn, cashSession, location);
            if (method == 'cash' &&
                refund >
                    await CashRepository(txn)
                        .expectedCashBalance(cashSession)) {
              throw StateError('Espèces insuffisantes pour le remboursement.');
            }
            await txn.insert('cash_transactions', {
              'id': const Uuid().v4(),
              'session_id': cashSession,
              'cash_register_id': register['cash_register_id'],
              'sale_id': sale,
              'customer_id': line['customer_id'],
              'transaction_type': 'refund',
              'payment_method': method,
              'amount_minor': refund,
              'reference': returnNumber,
              'note': reason.trim(),
              'created_by': session.userId,
              'created_at': utcNow()
            });
          }
          await txn.insert('sale_returns', {
            'id': id,
            'number': returnNumber,
            'sale_line_id': lineId,
            'session_id': refund > 0 ? cashSession : null,
            'quantity': posted,
            'credit_minor': credit,
            'refund_minor': refund,
            'disposition': disposition,
            'lot_id': lotId,
            'serial_id': serialId,
            'reason': reason.trim(),
            'created_by': session.userId,
            'created_at': utcNow()
          });
          if (disposition == 'RESTOCK') {
            await StockLedger.deposit(txn,
                productId: line['product_id'] as String,
                locationId: location,
                portion: StockPortion(posted, lotId: lotId, serialId: serialId),
                movement: 'RECEIPT',
                reference: returnNumber,
                note: 'Retour client',
                lineId: id);
          } else if (serialId != null) {
            await txn.update('stock_serial_numbers',
                {'status': 'OUT', 'updated_at': utcNow()},
                where: "id = ? AND status = 'SOLD'", whereArgs: [serialId]);
          }
          await session.audit(txn, 'CUSTOMER_RETURN_POSTED', 'sale_return', id,
              details: {'sale': sale, 'refund': refund});
          return id;
        });
      });
}
