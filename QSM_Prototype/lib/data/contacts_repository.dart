import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import 'money.dart';
import 'operation_transaction.dart';
import 'security_repository.dart';

class ContactsRepository {
  ContactsRepository(this.session);
  final QsmSession session;
  Database get _db => session.repository.db;
  final _uuid = const Uuid();
  static const currency = 'LOCAL';

  static const statementQuery = '''
    SELECT le.id, a.party_id, a.account_type AS role, le.created_at AS date,
      COALESCE(le.description, le.entry_type) AS description, le.signed_amount_minor AS amount,
      CASE WHEN le.source_type = 'OPENING' THEN 1 ELSE 0 END AS can_settle
    FROM qsm_ledger_entries le JOIN qsm_ledger_accounts a ON a.id = le.account_id
    UNION ALL
    SELECT d.id, c.party_id, 'CUSTOMER', COALESCE(d.validated_at,d.document_date),
      'Vente ' || d.document_number, CAST(ROUND(d.grand_total * 100) AS INTEGER), 0
    FROM sales_documents d JOIN customers c ON c.id = d.customer_id
    WHERE d.document_type = 'SALE' AND d.status = 'VALIDATED'
    UNION ALL
    SELECT t.id, c.party_id, 'CUSTOMER', t.created_at,
      CASE t.transaction_type WHEN 'payment' THEN 'Encaissement ' ELSE 'Remboursement ' END || d.document_number,
      CASE t.transaction_type WHEN 'payment' THEN -t.amount_minor ELSE t.amount_minor END, 0
    FROM cash_transactions t JOIN sales_documents d ON d.id = t.sale_id
    JOIN customers c ON c.id = d.customer_id
    WHERE t.transaction_type IN ('payment','refund')
    UNION ALL
    SELECT sr.id, c.party_id, 'CUSTOMER', sr.created_at, 'Retour ' || sr.number, -sr.credit_minor, 0
    FROM sale_returns sr JOIN sales_document_lines sl ON sl.id = sr.sale_line_id
    JOIN sales_documents d ON d.id = sl.document_id JOIN customers c ON c.id = d.customer_id
    UNION ALL
    SELECT i.id, s.party_id, 'SUPPLIER', i.invoice_date, 'Facture ' || i.invoice_number, i.total_minor, 0
    FROM supplier_invoices i JOIN suppliers s ON s.id = i.supplier_id WHERE i.status != 'CANCELLED'
    UNION ALL
    SELECT p.id, s.party_id, 'SUPPLIER', p.paid_at, 'Règlement ' || i.invoice_number, -p.amount_minor, 0
    FROM supplier_payments p JOIN supplier_invoices i ON i.id = p.invoice_id
    JOIN suppliers s ON s.id = i.supplier_id WHERE i.status != 'CANCELLED'
    UNION ALL
    SELECT r.id, s.party_id, 'SUPPLIER', r.created_at, 'Retour ' || r.number, -r.credit_minor, 0
    FROM purchase_returns r JOIN purchase_receipt_lines rl ON rl.id = r.receipt_line_id
    JOIN purchase_receipts pr ON pr.id = rl.receipt_id
    JOIN purchase_orders po ON po.id = pr.purchase_order_id JOIN suppliers s ON s.id = po.supplier_id
  ''';

  static Future<int> outstanding(DatabaseExecutor db, String role) async {
    final rows = await db.rawQuery('''
      SELECT COALESCE(SUM(balance),0) AS total FROM (
        SELECT SUM(amount) AS balance FROM ($statementQuery)
        WHERE role = ? AND party_id IS NOT NULL GROUP BY party_id HAVING balance > 0
      )
    ''', [role]);
    return rows.single['total'] as int;
  }

  Future<List<Map<String, Object?>>> parties() async {
    await session.check('contacts.manage');
    return _db.rawQuery('''
      SELECT p.*, (SELECT group_concat(r.role_code) FROM qsm_party_roles r WHERE r.party_id = p.id) AS roles,
        COALESCE(SUM(CASE WHEN e.role = 'CUSTOMER' THEN e.amount ELSE 0 END),0) AS receivable,
        COALESCE(SUM(CASE WHEN e.role = 'SUPPLIER' THEN e.amount ELSE 0 END),0) AS payable
      FROM qsm_parties p LEFT JOIN ($statementQuery) e ON e.party_id = p.id
      GROUP BY p.id ORDER BY p.display_name
    ''');
  }

  Future<List<Map<String, Object?>>> statement(String party) async {
    await session.check('contacts.manage');
    return _db.rawQuery('''
      SELECT rows.*, CASE WHEN can_settle = 1 THEN amount - COALESCE((
        SELECT SUM(a.amount_minor) FROM qsm_settlement_allocations a JOIN qsm_settlements s
        ON s.id = a.settlement_id WHERE a.ledger_entry_id = rows.id AND s.status = 'POSTED'
      ),0) ELSE 0 END AS remaining
      FROM ($statementQuery) rows WHERE party_id = ? ORDER BY date DESC
    ''', [party]);
  }

  Future<List<Map<String, Object?>>> addresses(String party) async {
    await session.check('contacts.manage');
    return _db.query('qsm_party_addresses',
        where: 'party_id = ?',
        whereArgs: [party],
        orderBy: 'is_default DESC, line1');
  }

  Future<String> createParty({
    required String code,
    required String name,
    required String type,
    required Set<String> roles,
    String? phone,
    String? email,
    String? address,
    String? notes,
    Transaction? transaction,
  }) async {
    if (code.trim().isEmpty ||
        name.trim().isEmpty ||
        roles.isEmpty ||
        roles.any((role) => !{'CUSTOMER', 'SUPPLIER'}.contains(role)) ||
        !{'PERSON', 'COMPANY'}.contains(type)) {
      throw ArgumentError('Code, nom et rôle du contact obligatoires.');
    }
    return inTransaction(transaction ?? _db, (txn) async {
      await session.check('contacts.manage', executor: txn);
      final id = _uuid.v4();
      final now = utcNow();
      final fields = {
        'phone': phone,
        'email': email,
        'notes': notes,
        'created_at': now,
        'updated_at': now
      };
      await txn.insert('qsm_parties', {
        'id': id,
        'party_code': code.trim(),
        'party_type': type,
        'display_name': name.trim(),
        ...fields
      });
      for (final role in roles) {
        await txn.insert('qsm_party_roles',
            {'party_id': id, 'role_code': role, 'created_at': now});
        final customer = role == 'CUSTOMER';
        await session.check(customer ? 'customers.manage' : 'suppliers.manage',
            executor: txn);
        await txn.insert(customer ? 'customers' : 'suppliers', {
          'id': _uuid.v4(),
          (customer ? 'customer_code' : 'code'): code.trim(),
          if (customer)
            'customer_type': type == 'PERSON' ? 'INDIVIDUAL' : 'COMPANY',
          'party_id': id,
          'name': name.trim(),
          'address': address,
          ...fields,
        });
      }
      if (address != null && address.trim().isNotEmpty) {
        await txn.insert('qsm_party_addresses', {
          'id': _uuid.v4(),
          'party_id': id,
          'line1': address.trim(),
          'is_default': 1
        });
      }
      await _audit(txn, 'PARTY_CREATED', id);
      return id;
    });
  }

  Future<void> addAddress(String party, String line, String? city) =>
      _db.transaction((txn) async {
        await session.check('contacts.manage', executor: txn);
        if (line.trim().isEmpty) throw ArgumentError('Adresse obligatoire.');
        await txn.insert('qsm_party_addresses', {
          'id': _uuid.v4(),
          'party_id': party,
          'line1': line.trim(),
          'city': city
        });
        await _audit(txn, 'ADDRESS_ADDED', party);
      });

  Future<String> openingEntry(String party, String role, int amount,
          String description, String key) =>
      _db.transaction((txn) async {
        await session.check('contacts.manage', executor: txn);
        return once(txn, 'contact.opening', key,
            [party, role, amount, description], session.userId, () async {
          if (amount <= 0 || description.trim().isEmpty)
            throw ArgumentError('Montant et motif obligatoires.');
          final roles = await txn.query('qsm_party_roles',
              where: 'party_id = ? AND role_code = ?',
              whereArgs: [party, role]);
          if (roles.isEmpty)
            throw StateError('Ce contact ne possède pas ce rôle.');
          final account = '$party:$role';
          await txn.insert(
              'qsm_ledger_accounts',
              {
                'id': account,
                'party_id': party,
                'account_type': role,
                'currency_code': currency,
                'created_at': utcNow()
              },
              conflictAlgorithm: ConflictAlgorithm.ignore);
          final id = _uuid.v4();
          await txn.insert('qsm_ledger_entries', {
            'id': id,
            'account_id': account,
            'entry_type': 'OPENING',
            'amount_minor': amount,
            'signed_amount_minor': amount,
            'source_type': 'OPENING',
            'description': description.trim(),
            'created_by': session.userId,
            'created_at': utcNow()
          });
          await _audit(txn, 'LEDGER_ENTRY_CREATED', party);
          return id;
        });
      });

  Future<String> settle(
          String party, String id, int amount, String method, String key) =>
      _db.transaction((txn) async {
        await session.check('contacts.manage', executor: txn);
        return once(txn, 'contact.settlement', key, [party, id, amount, method],
            session.userId, () async {
          if (amount <= 0 || !paymentMethods.containsKey(method))
            throw ArgumentError('Règlement invalide.');
          final entries = await txn.rawQuery('''
            SELECT le.*, a.account_type, le.amount_minor - COALESCE((
              SELECT SUM(sa.amount_minor) FROM qsm_settlement_allocations sa
              JOIN qsm_settlements s ON s.id = sa.settlement_id
              WHERE sa.ledger_entry_id = le.id AND s.status = 'POSTED'),0) AS remaining
            FROM qsm_ledger_entries le JOIN qsm_ledger_accounts a ON a.id = le.account_id
            WHERE le.id = ? AND a.party_id = ? AND le.source_type = 'OPENING' AND le.signed_amount_minor > 0
          ''', [id, party]);
          if (entries.isEmpty ||
              amount > (entries.single['remaining'] as int)) {
            throw StateError('Le règlement dépasse le solde de l’écriture.');
          }
          final entry = entries.single;
          final role = entry['account_type'] as String;
          final settlement = _uuid.v4(), now = utcNow();
          await txn.insert('qsm_settlements', {
            'id': settlement,
            'party_id': party,
            'account_type': role,
            'direction': role == 'CUSTOMER' ? 'RECEIPT' : 'PAYMENT',
            'amount_minor': amount,
            'currency_code': currency,
            'payment_method': method,
            'created_by': session.userId,
            'created_at': now
          });
          await txn.insert('qsm_settlement_allocations', {
            'id': _uuid.v4(),
            'settlement_id': settlement,
            'ledger_entry_id': id,
            'amount_minor': amount
          });
          await txn.insert('qsm_ledger_entries', {
            'id': _uuid.v4(),
            'account_id': entry['account_id'],
            'entry_type': 'SETTLEMENT',
            'amount_minor': amount,
            'signed_amount_minor': -amount,
            'source_type': 'SETTLEMENT',
            'source_id': settlement,
            'description': 'Règlement d’un solde initial',
            'created_by': session.userId,
            'created_at': now
          });
          await _audit(txn, 'SETTLEMENT_POSTED', party);
          return settlement;
        });
      });

  Future<void> _audit(Transaction txn, String action, String party) async {
    await txn.insert('qsm_contacts_audit', {
      'id': _uuid.v4(),
      'actor_user_id': session.userId,
      'action': action,
      'entity_type': 'party',
      'entity_id': party,
      'created_at': utcNow()
    });
    await session.audit(txn, action, 'party', party);
  }
}
