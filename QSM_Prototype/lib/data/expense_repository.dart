import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import 'cash_repository.dart';
import 'operation_transaction.dart';
import 'security_repository.dart';

class ExpenseRepository {
  ExpenseRepository(this.session);
  final QsmSession session;
  Database get _db => session.repository.db;

  Future<List<Map<String, Object?>>> list(String cashSession) async {
    await session.check('cash.manage');
    return _db.query('cash_expenses',
        where: 'session_id = ?',
        whereArgs: [cashSession],
        orderBy: 'created_at DESC');
  }

  Future<String> submit(String cashSession, int amount, String category,
          String description, String key,
          {String? receipt, bool personal = false}) =>
      _db.transaction((txn) async {
        await session.check('cash.manage', executor: txn);
        if (personal) await session.check('settings.manage', executor: txn);
        return once(
            txn,
            'expense.open',
            key,
            [
              cashSession,
              amount,
              category,
              description,
              receipt,
              if (personal) 'personal'
            ],
            session.userId, () async {
          if (amount <= 0 ||
              category.trim().isEmpty ||
              description.trim().isEmpty) {
            throw ArgumentError(
                'Montant, catégorie et description obligatoires.');
          }
          await _openSession(txn, cashSession);
          final limits = await txn.query('qsm_settings',
              where: "key = 'expense_approval_minor'");
          final limit =
              limits.isEmpty ? 0 : int.parse(limits.single['value'] as String);
          final id = const Uuid().v4();
          await txn.insert('cash_expenses', {
            'id': id,
            'session_id': cashSession,
            'amount_minor': amount,
            'category': category.trim(),
            'description': description.trim(),
            'receipt_reference': receipt,
            'expense_kind': personal ? 'personal' : 'business',
            'status': amount >= limit ? 'PENDING' : 'APPROVED',
            'created_by': session.userId,
            'created_at': utcNow()
          });
          await session.audit(txn, 'EXPENSE_SUBMITTED', 'expense', id,
              details: {
                'amount': amount,
                'kind': personal ? 'personal' : 'business'
              });
          return id;
        });
      });

  Future<void> decide(String expense,
          {required bool approve, String? reason}) =>
      _db.transaction((txn) async {
        await session.check('expenses.approve', executor: txn);
        if (!approve && (reason == null || reason.trim().isEmpty))
          throw ArgumentError('Motif du refus obligatoire.');
        final changed = await txn.update(
            'cash_expenses',
            {
              'status': approve ? 'APPROVED' : 'REJECTED',
              'decided_by': session.userId,
              'decided_at': utcNow(),
              'decision_note': reason?.trim(),
            },
            where: "id = ? AND status = 'PENDING'",
            whereArgs: [expense]);
        if (changed != 1) throw StateError('Ce dossier n’est plus en attente.');
        await session.audit(
            txn,
            approve ? 'EXPENSE_APPROVED' : 'EXPENSE_REJECTED',
            'expense',
            expense);
      });

  Future<String> pay(String expense, String key) =>
      _db.transaction((txn) async {
        await session.check('cash.manage', executor: txn);
        return once(txn, 'expense.pay', key, [expense], session.userId,
            () async {
          final rows = await txn.query('cash_expenses',
              where: "id = ? AND status = 'APPROVED'", whereArgs: [expense]);
          if (rows.isEmpty)
            throw StateError('La dépense doit être approuvée et non réglée.');
          final row = rows.single;
          final source = (await txn.query('cash_sessions',
                  columns: ['cash_register_id'],
                  where: 'id = ?',
                  whereArgs: [row['session_id']]))
              .single;
          final registers = await txn.query('cash_sessions',
              where: "cash_register_id = ? AND status = 'open'",
              whereArgs: [source['cash_register_id']]);
          if (registers.isEmpty)
            throw StateError(
                'Ouvrir une session sur cette caisse pour régler la dépense.');
          final cashSession = registers.single['id'] as String;
          final amount = row['amount_minor'] as int;
          if (amount >
              await CashRepository(txn).expectedCashBalance(cashSession)) {
            throw StateError(
                'Les espèces disponibles en caisse sont insuffisantes.');
          }
          final movement = const Uuid().v4();
          await txn.insert('cash_transactions', {
            'id': movement,
            'session_id': cashSession,
            'cash_register_id': source['cash_register_id'],
            'transaction_type': 'cash_out',
            'payment_method': 'cash',
            'amount_minor': amount,
            'reference': expense,
            'note': row['description'],
            'created_by': session.userId,
            'created_at': utcNow()
          });
          await txn.update(
              'cash_expenses',
              {
                'status': 'PAID',
                'paid_at': utcNow(),
                'paid_transaction_id': movement
              },
              where: 'id = ?',
              whereArgs: [expense]);
          await session.audit(txn, 'EXPENSE_PAID', 'expense', expense,
              details: {'movement': movement});
          return movement;
        });
      });

  Future<void> _openSession(DatabaseExecutor db, String id) async {
    if ((await db.query('cash_sessions',
            columns: ['id'],
            where: "id = ? AND status = 'open'",
            whereArgs: [id]))
        .isEmpty) {
      throw StateError('Une session ouverte est nécessaire.');
    }
  }
}
