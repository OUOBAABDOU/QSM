import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../models/cash_payment_input.dart';
import 'money.dart';
import 'operation_transaction.dart';

class CashRepository {
  final DatabaseExecutor db;
  final Uuid _uuid;

  CashRepository(this.db, {Uuid? uuid}) : _uuid = uuid ?? const Uuid();

  Future<String> createRegister({
    required String name,
    String? locationId,
  }) async {
    if (name.trim().isEmpty)
      throw ArgumentError('Le nom de la caisse est obligatoire.');
    final id = _uuid.v4();
    await db.insert('cash_registers', {
      'id': id,
      'name': name.trim(),
      'location_id': locationId,
      'is_active': 1,
      'created_at': DateTime.now().toUtc().toIso8601String(),
    });
    return id;
  }

  Future<List<Map<String, Object?>>> registers() =>
      db.query('cash_registers', where: 'is_active = 1', orderBy: 'name');

  Future<List<Map<String, Object?>>> sessions() => db.rawQuery('''
    SELECT s.*, r.name AS register_name
    FROM cash_sessions s JOIN cash_registers r ON r.id = s.cash_register_id
    ORDER BY s.opened_at DESC
  ''');

  Future<List<Map<String, Object?>>> transactions(String sessionId) =>
      db.rawQuery('''
    SELECT t.*, d.document_number AS sale_number, c.name AS customer_name
    FROM cash_transactions t
    LEFT JOIN sales_documents d ON d.id = t.sale_id
    LEFT JOIN customers c ON c.id = t.customer_id
    WHERE t.session_id = ?
    ORDER BY t.created_at DESC
  ''', [sessionId]);

  Future<List<Map<String, Object?>>> receivableSales() async =>
      (await _salesWithBalance(db))
          .where((row) => (row['remaining_minor'] as int) > 0)
          .toList();

  Future<List<Map<String, Object?>>> _salesWithBalance(
      DatabaseExecutor executor,
      {String? saleId}) async {
    final rows = await executor.rawQuery('''
      SELECT d.id, d.document_number, d.customer_id, d.grand_total,
        COALESCE((SELECT SUM(r.credit_minor) FROM sale_returns r
          JOIN sales_document_lines sl ON sl.id = r.sale_line_id
          WHERE sl.document_id = d.id), 0) AS return_minor,
        COALESCE((SELECT SUM(CASE t.transaction_type
          WHEN 'payment' THEN t.amount_minor
          WHEN 'refund' THEN -t.amount_minor
          ELSE 0 END) FROM cash_transactions t WHERE t.sale_id = d.id), 0) AS paid_minor
      FROM sales_documents d
      WHERE d.document_type = 'SALE' AND d.status = 'VALIDATED'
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
  }) async {
    if (openingAmountMinor < 0) {
      throw ArgumentError('Le fond de caisse ne peut pas être négatif.');
    }

    return inTransaction(db, (txn) async {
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
        'opened_by': openedBy,
        'opened_at': DateTime.now().toUtc().toIso8601String(),
        'opening_amount_minor': openingAmountMinor,
        'status': 'open',
      });
      return id;
    });
  }

  Future<String> recordPayment(
    CashPaymentInput input, {
    int? remainingAmount,
    String? createdBy,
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
        'created_by': createdBy,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      });
      return id;
    });
  }

  Future<int> recordCashMovement({
    required String sessionId,
    required String cashRegisterId,
    required String type, // cash_in ou cash_out
    required int amountMinor,
    String? note,
    String? createdBy,
  }) async {
    if (!['cash_in', 'cash_out'].contains(type)) {
      throw ArgumentError('Type de mouvement invalide.');
    }
    if (amountMinor <= 0) throw ArgumentError('Montant invalide.');

    return inTransaction(db, (txn) async {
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
      return txn.insert('cash_transactions', {
        'id': _uuid.v4(),
        'session_id': sessionId,
        'cash_register_id': cashRegisterId,
        'transaction_type': type,
        'payment_method': 'cash',
        'amount_minor': amountMinor,
        'note': note,
        'created_by': createdBy,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      });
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
  }) async {
    if (countedAmountMinor < 0) {
      throw ArgumentError('Le montant compté ne peut pas être négatif.');
    }
    await inTransaction(db, (txn) async {
      final rows = await txn.query(
        'cash_sessions',
        columns: ['id'],
        where: "id = ? AND status = 'open'",
        whereArgs: [sessionId],
        limit: 1,
      );
      if (rows.isEmpty) throw StateError('Session déjà clôturée ou inconnue.');

      final expected = await _expectedCashBalance(txn, sessionId);
      if (expected < 0)
        throw StateError(
            'Le solde théorique est négatif. Vérifier les mouvements.');

      await txn.update(
          'cash_sessions',
          {
            'closed_by': closedBy,
            'closed_at': DateTime.now().toUtc().toIso8601String(),
            'counted_amount_minor': countedAmountMinor,
            'expected_amount_minor': expected,
            'status': 'closed',
          },
          where: 'id = ?',
          whereArgs: [sessionId]);
    });
  }
}
