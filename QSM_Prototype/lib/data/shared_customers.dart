import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import 'mobile_store_protocol.dart';
import 'operation_transaction.dart';
import 'shared_credit_ledger.dart';
import 'shared_credit_migration.dart';

class SharedCustomers {
  static MobileRow request(MobileRow fields) {
    _fields(fields);
    return {
      'id': fields['id'],
      'kind': customerOperation,
      'reference': fields['customer_code'],
      'customer': fields,
      'stock': <MobileRow>[],
      'payments': <MobileRow>[],
    };
  }

  static Future<void> accept(Transaction txn, String id, MobileRow profile,
      String reference) async {
    final fields = _fields(profile);
    if (fields['customer_code'] != reference) throw invalidMobileRequest;
    final now = utcNow();
    try {
      await txn.insert('customers', {
        'id': id,
        ...fields,
        'created_at': now,
        'updated_at': now,
      });
    } on DatabaseException catch (error) {
      if (!error.isUniqueConstraintError()) rethrow;
      throw const MobileStoreError(409, 'CUSTOMER_CONFLICT',
          'Ce code client existe déjà sur l’hôte. Ouvre sa fiche pour vérifier.');
    }
  }

  static MobileRow _fields(MobileRow profile) {
    final type = mobileText(profile, 'customer_type', 12);
    final limit = profile['credit_limit_minor'];
    if (!{'COMPANY', 'INDIVIDUAL'}.contains(type) ||
        limit is! int ||
        limit < 0 ||
        limit > maxMobileMinor) {
      throw invalidMobileRequest;
    }
    return {
      'customer_code': mobileText(profile, 'customer_code', 120),
      'customer_type': type,
      'name': mobileText(profile, 'name', 240),
      'phone': _optional(profile, 'phone', 80),
      'email': _optional(profile, 'email', 240),
      'address': _optional(profile, 'address', 1000),
      'tax_number': _optional(profile, 'tax_number', 120),
      'notes': _optional(profile, 'notes', 2000),
      'credit_limit': limit / 100,
      'credit_limit_minor': limit,
    };
  }

  static String? _optional(MobileRow profile, String key, int max) {
    final value = profile[key];
    if (value == null || value is String && value.trim().isEmpty) return null;
    return mobileText(profile, key, max);
  }

  static Future<MobileRow> snapshot(Transaction txn, String? known) async {
    final data = {
      'customers': await txn.rawQuery('''
        SELECT id, customer_code, customer_type, name, phone, email, address,
          tax_number, notes, active, created_at, updated_at, credit_limit_minor
        FROM customers ORDER BY id
      '''),
      'credits': await txn.query('qsm_store_credits', orderBy: 'id'),
      'payments': await txn.query('qsm_store_credit_payments', orderBy: 'id'),
      'addresses': await txn.rawQuery('''
        SELECT a.id, c.id AS customer_id, a.address_type, a.line1, a.line2,
          a.city, a.region, a.postal_code, a.country_code, a.is_default
        FROM qsm_party_addresses a JOIN customers c ON c.party_id = a.party_id
        ORDER BY a.id
      '''),
      'entries': await txn.rawQuery('''
        SELECT e.id, c.id AS customer_id,
          COALESCE(e.description, e.entry_type) AS description,
          e.signed_amount_minor AS signed_minor, e.created_at AS recorded_at
        FROM qsm_ledger_entries e JOIN qsm_ledger_accounts a ON a.id = e.account_id
        JOIN customers c ON c.party_id = a.party_id
        WHERE a.account_type = 'CUSTOMER' ORDER BY e.id
      '''),
    };
    final revision = sha256Text(jsonEncode(data));
    return {'revision': revision, if (known != revision) 'data': data};
  }

  static Future<void> applySnapshot(Transaction txn, MobileRow data) async {
    try {
      final ids = <String, String>{};
      for (final profile in (data['customers'] as List).map(mobileObject)) {
        final id = profile['id'] as String;
        ids[id] = await _importCustomer(txn, id, profile);
      }
      for (final row in (data['addresses'] as List).map(mobileObject)) {
        final customer = (await txn.query('customers',
                columns: ['party_id'],
                where: 'id = ?',
                whereArgs: [_localId(ids, row)]))
            .single;
        final party = customer['party_id'];
        final fields = {
          for (final key in [
            'address_type', 'line1', 'line2', 'city', 'region', 'postal_code',
            'country_code', 'is_default',
          ])
            key: row[key],
          'party_id': party,
        };
        final existing = await txn.query('qsm_party_addresses',
            where: 'party_id = ?', whereArgs: [party]);
        if (!existing.any((a) => fields.entries.every((e) => a[e.key] == e.value))) {
          final updated = await txn.update('qsm_party_addresses', fields,
              where: 'id = ? AND party_id = ?', whereArgs: [row['id'], party]);
          if (updated == 0) {
            await txn.insert('qsm_party_addresses', {'id': row['id'], ...fields});
          }
        }
      }
      for (final row in (data['credits'] as List).map(mobileObject)) {
        await _insert(
          txn,
          'qsm_store_credits',
          {
            'id': row['id'],
            'customer_id': _localId(ids, row),
            'reference': row['reference'],
            'opened_minor': row['opened_minor'],
            'issued_at': row['issued_at'],
            'due_on': row['due_on'],
          },
        );
      }
      for (final row in (data['payments'] as List).map(mobileObject)) {
        await _insert(
          txn,
          'qsm_store_credit_payments',
          {
            'id': row['id'],
            'credit_id': row['credit_id'],
            'amount_minor': row['amount_minor'],
            'payment_method': row['payment_method'],
            'reference': row['reference'],
            'recorded_at': row['recorded_at'],
          },
        );
      }
      for (final row in (data['entries'] as List).map(mobileObject)) {
        await _insert(
          txn,
          'qsm_store_customer_entries',
          {
            'id': row['id'],
            'customer_id': _localId(ids, row),
            'description': row['description'],
            'signed_minor': row['signed_minor'],
            'recorded_at': row['recorded_at'],
          },
        );
      }
    } on DatabaseException catch (error) {
      if (!error.isUniqueConstraintError()) rethrow;
      throw StateError('Une fiche ou écriture client doit être rapprochée.');
    }
  }

  static Future<String> _importCustomer(
      Transaction txn, String id, MobileRow profile) async {
    final code = profile['customer_code'] as String;
    final matches = await txn.query('customers',
        where: 'store_customer_id = ? OR customer_code = ? COLLATE NOCASE',
        whereArgs: [id, code]);
    if (matches.length > 1) {
      throw StateError('Le code $code correspond à plusieurs fiches locales.');
    }
    final row = matches.singleOrNull;
    if (row != null && row['store_customer_id'] != id) {
      if (row['store_customer_id'] != null ||
          row['customer_type'] != profile['customer_type'] ||
          (row['name'] as String).trim().toLowerCase() !=
              (profile['name'] as String).trim().toLowerCase() ||
          ['phone', 'email', 'address', 'tax_number'].any((key) {
            final local = (row[key] as String?)?.trim().toLowerCase();
            final canonical = (profile[key] as String?)?.trim().toLowerCase();
            return local != null && local.isNotEmpty &&
                canonical != null && canonical.isNotEmpty && local != canonical;
          })) {
        throw StateError('Rapproche la fiche locale du client $code.');
      }
    }
    final local = row?['id'] as String? ?? id;
    // Historical profiles need not obey the entry form's length limits.
    final fields = {
      for (final key in [
        'customer_code', 'customer_type', 'name', 'phone', 'email', 'address',
        'tax_number', 'notes', 'active', 'updated_at',
      ])
        key: profile[key] ?? row?[key],
      'store_customer_id': id,
      'credit_limit': (profile['credit_limit_minor'] as int) / 100,
      'credit_limit_minor': profile['credit_limit_minor'],
    };
    if (row == null) {
      await txn.insert('customers',
          {'id': local, 'created_at': profile['created_at'], ...fields});
    } else if (fields.entries.any((field) => row[field.key] != field.value)) {
      await txn.update('customers', fields, where: 'id = ?', whereArgs: [local]);
      await txn.update(
        'qsm_parties',
        {
          'is_active': fields['active'],
          'party_type': fields['customer_type'] == 'COMPANY' ? 'COMPANY' : 'PERSON',
        },
        where: 'id = ?',
        whereArgs: [row['party_id']],
      );
    }
    return local;
  }

  static String _localId(Map<String, String> ids, MobileRow row) =>
      ids[row['customer_id']] ??
      (throw StateError('Une écriture du magasin référence un client inconnu.'));

  static Future<List<MobileRow>> submissions(DatabaseExecutor db) async {
    if (!await hasSharedCredit(db)) return [];
    return db.rawQuery('''
      SELECT o.reference, o.state, o.review_reason FROM qsm_outgoing_operations o
      JOIN qsm_starting_stock s ON s.store_id = o.store_id
      WHERE o.kind = ? AND NOT EXISTS (
        SELECT 1 FROM customers c WHERE c.store_customer_id = o.id
      ) AND NOT EXISTS (
        SELECT 1 FROM qsm_store_conflicts c WHERE c.store_id = o.store_id
          AND c.operation_id = o.id AND c.direction = 'OUTGOING' AND c.decision = 'RESOLVED'
      ) ORDER BY o.rowid DESC
    ''', [customerOperation]);
  }

  static Future<void> _insert(
      Transaction txn, String table, MobileRow row) async {
    final existing = (await txn.query(table,
            where: 'id = ?', whereArgs: [row['id']]))
        .singleOrNull;
    if (existing == null) {
      await txn.insert(table, row);
    } else if (row.entries.any((e) => existing[e.key] != e.value)) {
      throw StateError('Une écriture de crédit diffère du registre de l’hôte.');
    }
  }
}
