import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import 'mobile_store_access.dart';
import 'mobile_store_protocol.dart';
import 'mobile_store_scope.dart';
import 'money.dart';
import 'operation_transaction.dart';
import 'sales_repository.dart';
import 'security_repository.dart';
import 'store_operation_queue.dart';

class SharedCreditSubmissions {
  static Future<void> sale(
    Transaction txn,
    QsmSession actor, {
    required MobileRow document,
    required String cashSession,
    required String register,
    required List<MobileRow> tenders,
    required MobileStoreScope scope,
    Map<String, Object?>? consignmentCreditApplication,
    String? dueOn,
  }) async {
    final id = document['id'] as String;
    final customerId = document['customer_id'] as String;
    final customer = (await txn.query('customers',
            columns: ['store_customer_id'],
            where: 'id = ? AND active = 1',
            whereArgs: [customerId]))
        .singleOrNull;
    if (customer == null) throw StateError('Client introuvable ou inactif.');
    final storeId =
        scope == MobileStoreScope.host ? customerId : customer['store_customer_id'];
    if (storeId == null) {
      throw StateError(
          'Choisis une fiche client confirmée par le téléphone hôte.');
    }
    if ((await txn.query('qsm_credit_submissions',
            columns: ['id'], where: 'id = ?', whereArgs: [id]))
        .isNotEmpty) {
      throw StateError('Cette vente figure déjà dans le journal du magasin.');
    }
    await StoreOperationQueue.recordCreditSale(
        txn, document, actor.userId, register, tenders.map(_wire).toList(), {
      'customer_id': storeId,
      'due_on': dueOn,
    }, consignmentCreditApplication: consignmentCreditApplication);
    await _record(txn, id, cashSession, customerId, actor.userId, tenders,
        dueOn: dueOn);
    if (scope == MobileStoreScope.host) await _confirmOnHost(txn, actor, id);
  }

  static Future<void> payment(
    Transaction txn,
    QsmSession actor, {
    required MobileRow credit,
    required String cashSession,
    required String reference,
    required MobileRow tender,
    required MobileStoreScope scope,
  }) async {
    final id = tender['id'] as String;
    final creditId = credit['id'] as String;
    await StoreOperationQueue.recordCreditPayment(
        txn, id, creditId, reference, actor.userId, _wire(tender));
    await _record(txn, id, cashSession, credit['customer_id'] as String,
        actor.userId, [tender],
        creditId: creditId);
    if (scope == MobileStoreScope.host) await _confirmOnHost(txn, actor, id);
  }

  static MobileRow _wire(MobileRow tender) => {
        'id': tender['id'],
        'amount_minor': tender['amount_minor'],
        'method': tender['method'],
      };

  static Future<void> _record(
    Transaction txn,
    String id,
    String session,
    String customerId,
    String actor,
    List<MobileRow> tenders, {
    String? creditId,
    String? dueOn,
  }) async {
    await txn.insert('qsm_credit_submissions', {
      'id': id,
      'cash_session_id': session,
      'credit_id': creditId,
      'customer_id': customerId,
      'actor_user_id': actor,
      'created_at': utcNow(),
      'due_on': dueOn,
      'tenders': jsonEncode(tenders),
    });
  }

  static Future<void> _confirmOnHost(
      Transaction txn, QsmSession actor, String id) async {
    final row = (await txn.query('qsm_outgoing_operations',
            columns: ['payload'], where: 'id = ?', whereArgs: [id]))
        .single;
    final operation = mobileObject(jsonDecode(row['payload'] as String));
    final accepted = await MobileStoreAccess.postCredit(txn, actor, operation);
    await txn.update(
        'qsm_outgoing_operations',
        {'state': 'SYNCED', 'server_position': accepted['position']},
        where: 'id = ?',
        whereArgs: [id]);
    await apply(txn, id,
        reference: mobileObject(accepted['operation'])['reference'] as String,
        acceptedAt: accepted['accepted_at'] as String);
  }

  /// Called in the transaction that advances the sale or payment's cursor.
  static Future<void> apply(
    Transaction txn,
    String id, {
    required String reference,
    required String acceptedAt,
  }) async {
    final submission = (await txn.query('qsm_credit_submissions',
            where: 'id = ?', whereArgs: [id]))
        .singleOrNull;
    if (submission == null) return;
    final session = submission['cash_session_id'];
    final register = (await txn.query('cash_sessions',
            columns: ['cash_register_id'],
            where: "id = ? AND status = 'open'",
            whereArgs: [session]))
        .singleOrNull;
    if (register == null) {
      throw StateError('La caisse de cette opération doit être ouverte.');
    }
    final creditId = submission['credit_id'];
    final tenders = (jsonDecode(submission['tenders'] as String) as List)
        .map(mobileObject)
        .toList();
    if (creditId == null) {
      await SalesRepository(txn).validateSale(id, share: false);
      await txn.rawUpdate('''
        UPDATE sales_documents SET cash_session_id = ?, credit_due_on = ?,
          created_by = COALESCE(created_by, ?) WHERE id = ?
      ''', [session, submission['due_on'], submission['actor_user_id'], id]);
      final existing = await txn.query('qsm_store_credits',
          columns: ['id'], where: 'id = ?', whereArgs: [id]);
      if (existing.isEmpty) {
        final sale = (await txn.query('sales_documents',
                columns: ['grand_total'], where: 'id = ?', whereArgs: [id]))
            .single;
        final paid = tenders.fold<int>(
            0, (sum, tender) => sum + (tender['amount_minor'] as int));
        final consignmentApplied = (await txn.rawQuery('''
          SELECT COALESCE(SUM(signed_minor),0) AS amount
          FROM qsm_store_customer_entries
          WHERE sale_id = ? AND description = 'Crédit consigne utilisé'
        ''', [id])).single['amount'] as int;
        await txn.insert('qsm_store_credits', {
          'id': id,
          'customer_id': submission['customer_id'],
          'reference': reference,
          'opened_minor': amountInMinorUnits(sale['grand_total'] as num) - paid - consignmentApplied,
          'issued_at': acceptedAt,
          'due_on': submission['due_on'],
        });
      }
    } else if ((await txn.query('qsm_store_credit_payments',
            columns: ['id'], where: 'id = ?', whereArgs: [id]))
        .isEmpty) {
      final tender = tenders.single;
      await txn.insert('qsm_store_credit_payments', {
        'id': id,
        'credit_id': creditId,
        'amount_minor': tender['amount_minor'],
        'payment_method': tender['method'],
        'reference': reference,
        'recorded_at': acceptedAt,
      });
    }
    for (final tender in tenders) {
      await txn.insert('cash_transactions', {
        'id': tender['id'],
        'session_id': session,
        'cash_register_id': register['cash_register_id'],
        'sale_id': creditId == null ? id : null,
        'store_credit_id': creditId,
        'customer_id': submission['customer_id'],
        'transaction_type': 'payment',
        'payment_method': tender['method'],
        'amount_minor': tender['amount_minor'],
        'reference': tender['reference'],
        'note': tender['note'],
        'created_by': submission['actor_user_id'],
        'created_at': submission['created_at'],
      });
    }
    await appendAudit(txn,
        action: creditId == null ? 'POS_SALE_POSTED' : 'CREDIT_PAYMENT_POSTED',
        entity: creditId == null ? 'sale' : 'cash_transaction',
        id: id,
        actorId: submission['actor_user_id'] as String,
        details: {'cash_session': session, 'credit_id': creditId});
    await txn.delete('qsm_credit_submissions', where: 'id = ?', whereArgs: [id]);
  }
}
