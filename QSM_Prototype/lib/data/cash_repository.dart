import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../models/cash_payment_input.dart';
import 'mobile_store_scope.dart';
import 'money.dart';
import 'operation_transaction.dart';
import 'security_repository.dart';
import 'shared_credit_ledger.dart';
import 'shared_credit_migration.dart';
import 'shared_credit_submissions.dart';
import 'store_operation_queue.dart';

class CashRepository {
  final DatabaseExecutor db;
  final Uuid _uuid;

  CashRepository(this.db, {Uuid? uuid}) : _uuid = uuid ?? const Uuid();

  Future<String> createRegister({
    required String name,
    String? locationId,
    QsmSession? actor,
  }) async {
    if (name.trim().isEmpty)
      throw ArgumentError('Le nom de la caisse est obligatoire.');
    return inTransaction(db, (txn) async {
      await actor?.check('cash.manage', executor: txn);
      final id = _uuid.v4();
      await txn.insert('cash_registers', {
        'id': id,
        'name': name.trim(),
        'location_id': locationId,
        'is_active': 1,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      });
      await actor?.audit(txn, 'CASH_REGISTER_CREATED', 'cash_register', id,
          details: {'name': name.trim()});
      return id;
    });
  }

  Future<List<Map<String, Object?>>> registers() =>
      db.query('cash_registers', where: 'is_active = 1', orderBy: 'name');

  Future<List<Map<String, Object?>>> sessions() => db.rawQuery('''
    SELECT s.*, r.name AS register_name
    FROM cash_sessions s JOIN cash_registers r ON r.id = s.cash_register_id
    ORDER BY s.opened_at DESC
  ''');

  Future<List<Map<String, Object?>>> transactions(String sessionId) async {
    final share = await hasSharedCredit(db);
    return db.rawQuery('''
    SELECT t.*, ${share ? 'COALESCE(d.document_number, b.reference)' : 'd.document_number'}
      AS sale_number, c.name AS customer_name
    FROM cash_transactions t
    LEFT JOIN sales_documents d ON d.id = t.sale_id
    LEFT JOIN customers c ON c.id = t.customer_id
    ${share ? 'LEFT JOIN qsm_store_credits b ON b.id = t.store_credit_id' : ''}
    WHERE t.session_id = ?
    ORDER BY t.created_at DESC
  ''', [sessionId]);
  }

  Future<List<Map<String, Object?>>> receivableSales() async {
    final local = await _salesWithBalance(db);
    final shared = await hasSharedCredit(db) ? await db.rawQuery('''
            SELECT b.id, b.reference AS document_number, b.customer_id, b.due_on,
              b.remaining_minor, c.name AS customer_name, 1 AS shared_credit
            FROM qsm_store_credit_balances b JOIN customers c ON c.id = b.customer_id
            ORDER BY b.issued_at DESC
          ''') : const <Map<String, Object?>>[];
    final creditIds = shared.map((row) => row['id']).toSet();
    return [
      for (final row in shared)
        if ((row['remaining_minor'] as int) > 0) row,
      for (final row in local)
        if (!creditIds.contains(row['id']) &&
            (row['remaining_minor'] as int) > 0)
          row,
    ];
  }

  Future<List<Map<String, Object?>>> creditSubmissions(String session) async {
    if (!await hasSharedCredit(db)) return [];
    return db.rawQuery('''
      SELECT o.kind, o.reference, o.state, o.review_reason FROM qsm_credit_submissions c
      JOIN qsm_outgoing_operations o ON o.id = c.id
      WHERE c.cash_session_id = ? AND NOT EXISTS (
        SELECT 1 FROM qsm_store_conflicts r WHERE r.store_id = o.store_id
          AND r.operation_id = o.id AND r.direction = 'OUTGOING' AND r.decision = 'RESOLVED'
      ) ORDER BY o.rowid DESC
    ''', [session]);
  }

  Future<List<Map<String, Object?>>> _salesWithBalance(
      DatabaseExecutor executor,
      {String? saleId}) async {
    final rows = await executor.rawQuery('''
      SELECT d.id, d.document_number, d.customer_id, d.grand_total,
        d.credit_due_on AS due_on,
        COALESCE((SELECT SUM(r.credit_minor) FROM sale_returns r
          JOIN sales_document_lines sl ON sl.id = r.sale_line_id
          WHERE sl.document_id = d.id), 0) AS return_minor,
        COALESCE((SELECT SUM(CASE t.transaction_type
          WHEN 'payment' THEN t.amount_minor
          WHEN 'refund' THEN CASE WHEN t.reference = 'CONSIGNE' THEN 0 ELSE -t.amount_minor END
          ELSE 0 END) FROM cash_transactions t WHERE t.sale_id = d.id), 0)
        + COALESCE((SELECT SUM(e.amount_minor) FROM consignment_account_entries e
          WHERE e.sale_id = d.id AND e.entry_type IN ('apply','writeoff')), 0)
        + COALESCE((SELECT SUM(-e.signed_minor) FROM qsm_store_customer_entries e
          WHERE e.sale_id = d.id AND e.description = 'Paiement par crédit consigne'), 0)
        - COALESCE((SELECT SUM(e.signed_minor) FROM qsm_store_customer_entries e
          WHERE e.sale_id = d.id AND e.description = 'Consigne déduite · impayé'), 0) AS paid_minor
      FROM sales_documents d
      WHERE d.document_type = 'SALE' AND d.status = 'VALIDATED'
        AND d.origin != 'STORE'
        AND (? IS NULL OR d.id = ?)
      ORDER BY d.document_date DESC
    ''', [saleId, saleId]);
    return rows
        .map((row) => {
              ...row,
              'remaining_minor': amountInMinorUnits(row['grand_total'] as num) -
                  (row['paid_minor'] as int) -
                  (row['return_minor'] as int),
            })
        .toList();
  }

  Future<String> openSession({
    required String cashRegisterId,
    required int openingAmountMinor,
    String? openedBy,
    QsmSession? actor,
  }) async {
    if (openingAmountMinor < 0) {
      throw ArgumentError('Le fond de caisse ne peut pas être négatif.');
    }

    return inTransaction(db, (txn) async {
      await actor?.check('cash.manage', executor: txn);
      final active = await txn.query(
        'cash_sessions',
        columns: ['id'],
        where: "cash_register_id = ? AND status = 'open'",
        whereArgs: [cashRegisterId],
        limit: 1,
      );
      if (active.isNotEmpty) {
        throw StateError('Cette caisse possède déjà une session ouverte.');
      }

      final register = await txn.query(
        'cash_registers',
        columns: ['id'],
        where: 'id = ? AND is_active = 1',
        whereArgs: [cashRegisterId],
        limit: 1,
      );
      if (register.isEmpty) throw StateError('Caisse inconnue ou inactive.');

      final id = _uuid.v4();
      await txn.insert('cash_sessions', {
        'id': id,
        'cash_register_id': cashRegisterId,
        'opened_by': actor?.userId ?? openedBy,
        'opened_at': DateTime.now().toUtc().toIso8601String(),
        'opening_amount_minor': openingAmountMinor,
        'status': 'open',
      });
      await actor?.audit(txn, 'CASH_SESSION_OPENED', 'cash_session', id,
          details: {
            'cash_register_id': cashRegisterId,
            'opening_amount_minor': openingAmountMinor
          });
      return id;
    });
  }

  Future<String> recordPayment(
    CashPaymentInput input, {
    int? remainingAmount,
    String? createdBy,
    QsmSession? actor,
    bool partOfPosSale = false,
    String? operationKey,
  }) async {
    if (input.amountMinor <= 0) {
      throw ArgumentError('Le montant doit être supérieur à zéro.');
    }
    if (!paymentMethods.containsKey(input.paymentMethod)) {
      throw ArgumentError('Mode de paiement invalide.');
    }
    if (remainingAmount != null && input.amountMinor > remainingAmount) {
      throw StateError('Le paiement dépasse le montant restant dû.');
    }

    return inTransaction(db, (txn) async {
      await actor?.check('cash.manage', executor: txn);
      final sessions = await txn.query(
        'cash_sessions',
        columns: ['id'],
        where: "id = ? AND cash_register_id = ? AND status = 'open'",
        whereArgs: [input.sessionId, input.cashRegisterId],
        limit: 1,
      );
      if (sessions.isEmpty) throw StateError('Session de caisse non ouverte.');

      var customerId = input.customerId;
      final saleId = input.saleId;
      if (saleId != null) {
        final credit = !partOfPosSale && await hasSharedCredit(txn)
            ? await SharedCreditLedger.credit(txn, saleId)
            : null;
        if (credit != null) {
          if (actor == null) {
            throw StateError('Connecte-toi à QSM pour régler ce crédit.');
          }
          final scope = await MobileStoreScope.of(txn);
          if (scope == MobileStoreScope.standalone) {
            throw StateError('Rétablis l’association au téléphone hôte.');
          }
          Future<String> submit() async {
            if (input.amountMinor > (credit['remaining_minor'] as int) ||
                customerId != null && customerId != credit['customer_id']) {
              throw StateError('Vérifie le client et le reste à régler.');
            }
            final id = _uuid.v4();
            await SharedCreditSubmissions.payment(
              txn,
              actor,
              credit: credit,
              cashSession: input.sessionId,
              reference: input.reference ?? credit['reference'] as String,
              tender: {
                'id': id,
                'method': input.paymentMethod,
                'amount_minor': input.amountMinor,
                'reference': input.reference,
                'note': input.note,
              },
              scope: scope,
            );
            return id;
          }

          return operationKey == null
              ? submit()
              : once(
                  txn,
                  'credit.payment',
                  operationKey,
                  [
                    saleId,
                    input.sessionId,
                    input.amountMinor,
                    input.paymentMethod,
                    input.reference,
                    input.note,
                    input.customerId,
                  ],
                  actor.userId,
                  submit);
        }
        final sales = await _salesWithBalance(txn, saleId: saleId);
        if (sales.isEmpty) throw StateError('Sélectionner une vente validée.');
        final sale = sales.single;
        if (input.amountMinor > (sale['remaining_minor'] as int)) {
          throw StateError('Le paiement dépasse le montant restant dû.');
        }
        if (customerId != null && customerId != sale['customer_id']) {
          throw StateError(
              'Le client sélectionné ne correspond pas à cette vente.');
        }
        customerId = sale['customer_id'] as String?;
      }

      Future<String> post() async {
        final id = _uuid.v4();
        await txn.insert('cash_transactions', {
          'id': id,
          'session_id': input.sessionId,
          'cash_register_id': input.cashRegisterId,
          'sale_id': input.saleId,
          'customer_id': customerId,
          'transaction_type': 'payment',
          'payment_method': input.paymentMethod,
          'amount_minor': input.amountMinor,
          'reference': input.reference,
          'note': input.note,
          'created_by': actor?.userId ?? createdBy,
          'created_at': DateTime.now().toUtc().toIso8601String(),
        });
        if (!partOfPosSale) {
          await StoreOperationQueue.recordPayment(
              txn, id, input, actor?.userId ?? createdBy);
          await actor?.audit(
              txn, 'CASH_PAYMENT_RECORDED', 'cash_transaction', id,
              details: {
                'cash_session_id': input.sessionId,
                'payment_method': input.paymentMethod,
                'amount_minor': input.amountMinor,
                'sale_id': input.saleId,
                'reference': input.reference,
              });
        }
        return id;
      }

      if (partOfPosSale || operationKey == null) return post();
      return once(
          txn,
          'cash.payment',
          operationKey,
          [
            input.sessionId,
            input.cashRegisterId,
            input.saleId,
            customerId,
            input.paymentMethod,
            input.amountMinor,
            input.reference,
            input.note,
            remainingAmount,
          ],
          actor?.userId,
          post);
    });
  }

  Future<int> recordCashMovement({
    required String sessionId,
    required String cashRegisterId,
    required String type, // cash_in ou cash_out
    required int amountMinor,
    String? note,
    String? createdBy,
    QsmSession? actor,
  }) async {
    if (!['cash_in', 'cash_out'].contains(type)) {
      throw ArgumentError('Type de mouvement invalide.');
    }
    if (amountMinor <= 0) throw ArgumentError('Montant invalide.');

    return inTransaction(db, (txn) async {
      await actor?.check('cash.manage', executor: txn);
      final rows = await txn.query(
        'cash_sessions',
        columns: ['id'],
        where: "id = ? AND cash_register_id = ? AND status = 'open'",
        whereArgs: [sessionId, cashRegisterId],
        limit: 1,
      );
      if (rows.isEmpty) throw StateError('Session de caisse non ouverte.');
      if (type == 'cash_out' &&
          amountMinor > await _expectedCashBalance(txn, sessionId)) {
        throw StateError(
            'Les espèces disponibles en caisse sont insuffisantes.');
      }
      final id = _uuid.v4();
      final rowId = await txn.insert('cash_transactions', {
        'id': id,
        'session_id': sessionId,
        'cash_register_id': cashRegisterId,
        'transaction_type': type,
        'payment_method': 'cash',
        'amount_minor': amountMinor,
        'note': note,
        'created_by': actor?.userId ?? createdBy,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      });
      await actor?.audit(txn, 'CASH_MOVEMENT_RECORDED', 'cash_transaction', id,
          details: {
            'cash_session_id': sessionId,
            'transaction_type': type,
            'amount_minor': amountMinor,
          });
      return rowId;
    });
  }

  /// Solde théorique en espèces : fond initial + entrées espèces - sorties espèces.
  /// Les paiements non-espèces ne sont pas inclus dans ce solde.
  Future<int> expectedCashBalance(String sessionId) =>
      _expectedCashBalance(db, sessionId);

  Future<int> _expectedCashBalance(
      DatabaseExecutor executor, String sessionId) async {
    final sessions = await executor.query(
      'cash_sessions',
      columns: ['opening_amount_minor'],
      where: 'id = ?',
      whereArgs: [sessionId],
      limit: 1,
    );
    if (sessions.isEmpty) throw StateError('Session introuvable.');

    final rows = await executor.rawQuery('''
      SELECT
        COALESCE(SUM(CASE
          WHEN transaction_type = 'payment' AND payment_method = 'cash'
            THEN amount_minor
          WHEN transaction_type = 'cash_in' THEN amount_minor
          WHEN transaction_type = 'cash_out' THEN -amount_minor
          WHEN transaction_type = 'refund' AND payment_method = 'cash'
            THEN -amount_minor
          ELSE 0 END), 0) AS movement_total
      FROM cash_transactions
      WHERE session_id = ?
    ''', [sessionId]);

    return (sessions.first['opening_amount_minor'] as int) +
        (rows.first['movement_total'] as int);
  }

  Future<void> closeSession({
    required String sessionId,
    required int countedAmountMinor,
    String? closedBy,
    QsmSession? actor,
  }) async {
    if (countedAmountMinor < 0) {
      throw ArgumentError('Le montant compté ne peut pas être négatif.');
    }
    await inTransaction(db, (txn) async {
      await actor?.check('cash.manage', executor: txn);
      final rows = await txn.query(
        'cash_sessions',
        columns: ['id'],
        where: "id = ? AND status = 'open'",
        whereArgs: [sessionId],
        limit: 1,
      );
      if (rows.isEmpty) throw StateError('Session déjà clôturée ou inconnue.');
      if (await hasSharedCredit(txn)) {
        final pending = await txn.rawQuery('''
          SELECT 1 FROM qsm_credit_submissions c
          JOIN qsm_outgoing_operations o ON o.id = c.id
          WHERE c.cash_session_id = ? AND o.state IN ('PENDING','SYNCED') LIMIT 1
        ''', [sessionId]);
        if (pending.isNotEmpty) {
          throw StateError(
              'Synchronise les ventes et règlements à crédit de cette session avant de la clôturer.');
        }
      }

      final expected = await _expectedCashBalance(txn, sessionId);
      if (expected < 0)
        throw StateError(
            'Le solde théorique est négatif. Vérifier les mouvements.');

      await txn.update(
          'cash_sessions',
          {
            'closed_by': actor?.userId ?? closedBy,
            'closed_at': DateTime.now().toUtc().toIso8601String(),
            'counted_amount_minor': countedAmountMinor,
            'expected_amount_minor': expected,
            'status': 'closed',
          },
          where: 'id = ?',
          whereArgs: [sessionId]);
      await actor?.audit(txn, 'CASH_SESSION_CLOSED', 'cash_session', sessionId,
          details: {
            'expected_amount_minor': expected,
            'counted_amount_minor': countedAmountMinor,
            'variance_minor': countedAmountMinor - expected,
          });
    });
  }
}
