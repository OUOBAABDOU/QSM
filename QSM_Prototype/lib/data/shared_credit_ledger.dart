import 'package:sqflite/sqflite.dart';

import 'mobile_store_protocol.dart';
import 'operation_transaction.dart';

const customerOperation = 'CUSTOMER';
const creditPaymentOperation = 'CREDIT_PAYMENT';

String? creditDueOn(String? input) {
  final value = input?.trim();
  if (value == null || value.isEmpty) return null;
  final date = DateTime.tryParse('${value}T00:00:00Z');
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value) ||
      date == null ||
      date.year <= 0 ||
      date.toIso8601String().substring(0, 10) != value) {
    throw const FormatException('Saisis une échéance au format AAAA-MM-JJ.');
  }
  return value;
}

class SharedCreditLedger {
  static Future<MobileRow?> credit(DatabaseExecutor db, String id) async =>
      (await db.query('qsm_store_credit_balances',
              where: 'id = ?', whereArgs: [id]))
          .singleOrNull;

  static Future<MobileRow> prepareSale(
    Transaction txn,
    String id,
    String reference,
    MobileRow body,
    int remaining,
    MobileActor actor,
  ) async {
    final permission = await txn.query('qsm_role_permissions',
        columns: ['role_id'],
        where: "role_id = ? AND permission_code = 'sales.credit'",
        whereArgs: [actor.role]);
    if (permission.isEmpty) {
      throw const MobileStoreError(403, 'STORE_OPERATION_DENIED',
          'Le compte associé doit être autorisé à vendre à crédit.');
    }
    if (remaining <= 0) throw invalidMobileRequest;
    final customerId = mobileText(body, 'customer_id', 100);
    final customer = (await txn.query('customers',
            where: 'id = ? AND active = 1', whereArgs: [customerId]))
        .singleOrNull;
    if (customer == null) {
      throw const MobileStoreError(409, 'CUSTOMER_CONFLICT',
          'Le client doit être actif sur le téléphone hôte.');
    }
    if ((await txn.query('qsm_store_credits',
            columns: ['id'], where: 'reference = ?', whereArgs: [reference]))
        .isNotEmpty) {
      throw const MobileStoreError(409, 'CREDIT_REFERENCE_USED',
          'Cette référence de vente à crédit est déjà utilisée dans le magasin.');
    }
    final limit = customer['credit_limit_minor'] as int;
    if (limit > 0) {
      final balance = (await txn.rawQuery('''
        SELECT COALESCE((SELECT SUM(remaining_minor) FROM qsm_store_credit_balances
          WHERE customer_id = ?), 0) +
          COALESCE((SELECT SUM(l.signed_amount_minor) FROM qsm_ledger_entries l
            JOIN qsm_ledger_accounts a ON a.id = l.account_id
            WHERE a.party_id = ? AND a.account_type = 'CUSTOMER'), 0) AS amount
      ''', [customerId, customer['party_id']])).single['amount'] as int;
      if (remaining > limit - balance) {
        throw const MobileStoreError(409, 'CREDIT_LIMIT',
            'Le plafond de crédit du client serait dépassé.');
      }
    }
    final due = body['due_on'];
    if (due != null && due is! String) throw invalidMobileRequest;
    return {
      'id': id,
      'customer_id': customerId,
      'reference': reference,
      'opened_minor': remaining,
      'issued_at': utcNow(),
      'due_on': creditDueOn(due as String?),
    };
  }

  static Future<MobileRow> preparePayment(
    Transaction txn,
    String paymentId,
    String creditId,
    MobileRow payment,
    String reference,
  ) async {
    final account = await credit(txn, creditId);
    final amount = payment['amount_minor'] as int;
    if (account == null || amount > (account['remaining_minor'] as int)) {
      throw const MobileStoreError(409, 'CREDIT_PAYMENT_EXCESS',
          'Le montant dépasse le reste à régler sur le téléphone hôte.');
    }
    return {
      'id': paymentId,
      'credit_id': creditId,
      'amount_minor': amount,
      'payment_method': payment['method'],
      'reference': reference,
      'recorded_at': utcNow(),
    };
  }
}
