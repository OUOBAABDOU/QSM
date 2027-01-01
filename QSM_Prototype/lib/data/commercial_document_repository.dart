import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../models/commercial_document.dart';
import '../models/sale_tariff.dart';
import 'money.dart';
import 'operation_transaction.dart';
import 'security_repository.dart';
import 'shared_credit_migration.dart';

typedef _DocumentContents = ({
  Map<String, String> fields,
  List<String> columns,
  List<List<String>> lines,
  Map<String, int> totals,
});

class CommercialDocumentRepository {
  CommercialDocumentRepository(this.session);

  final QsmSession session;
  static const _identityKey = 'commercial_document_identity';
  Database get _db => session.repository.db;

  Future<BusinessIdentity> settings() async {
    await session.check('settings.manage');
    return _identity(_db);
  }

  Future<void> saveSettings(BusinessIdentity identity) async {
    if (identity.name.isEmpty) {
      throw ArgumentError('Renseigner le nom de l’entreprise.');
    }
    if (!RegExp(r'^[A-Z]{3}$').hasMatch(identity.currency)) {
      throw ArgumentError(
          'Saisir le code à trois lettres de la devise, par exemple XOF.');
    }
    await _db.transaction((txn) async {
      await session.check('settings.manage', executor: txn);
      final previous = await _identity(txn);
      if (previous.currency != identity.currency) {
        final used = await txn.rawQuery('''
          SELECT 1 FROM stock_movements
          UNION ALL SELECT 1 FROM sales_documents WHERE status = 'VALIDATED'
          UNION ALL SELECT 1 FROM cash_transactions
          LIMIT 1
        ''');
        if (used.isNotEmpty) {
          throw StateError(
              'La devise ne peut plus être modifiée après une opération validée.');
        }
      }
      await txn.insert(
        'qsm_settings',
        {'key': _identityKey, 'value': jsonEncode(identity.toJson())},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await session.audit(txn, 'DOCUMENT_SETTINGS_CHANGED', 'settings', null);
    });
  }

  Future<CommercialDocument> issue(
          CommercialDocumentKind kind, String source) =>
      _db.transaction((txn) async {
        await session.check('documents.issue', executor: txn);
        await session.check(kind.sourcePermission, executor: txn);
        final existing = await txn.query(
          'commercial_documents',
          where: 'kind = ? AND source_id = ?',
          whereArgs: [kind.name, source],
        );
        if (existing.isNotEmpty) {
          return CommercialDocument.fromJson(
            jsonDecode(existing.single['snapshot_json'] as String)
                as Map<String, dynamic>,
          );
        }

        final issuer = await _identity(txn);
        if (issuer.name.isEmpty) {
          throw StateError(
            'Renseigner l’identité commerciale dans Administration avant d’émettre un document.',
          );
        }
        final contents = switch (kind) {
          CommercialDocumentKind.invoice =>
            await _invoice(txn, source, issuer.currency),
          CommercialDocumentKind.receipt => await _receipt(txn, source),
          CommercialDocumentKind.creditNote =>
            await _creditNote(txn, source, issuer.currency),
          CommercialDocumentKind.consignmentReturn =>
            await _consignmentReturn(txn, source, issuer.currency),
        };
        final last = await txn.query('commercial_document_sequences',
            columns: ['last_issued'],
            where: 'kind = ?',
            whereArgs: [kind.name]);
        final sequence =
            last.isEmpty ? 1 : (last.single['last_issued'] as int) + 1;
        final now = utcNow();
        final document = CommercialDocument(
          kind: kind,
          number: '${kind.prefix}-${sequence.toString().padLeft(6, '0')}',
          issuedOn: now.substring(0, 10),
          issuer: issuer,
          fields: contents.fields,
          columns: contents.columns,
          lines: contents.lines,
          totals: contents.totals,
        );
        await txn.insert('commercial_documents', {
          'kind': kind.name,
          'source_id': source,
          'sequence': sequence,
          'snapshot_json': jsonEncode(document.toJson()),
          'created_by': session.userId,
          'created_at': now,
        });
        await txn.insert('commercial_document_sequences',
            {'kind': kind.name, 'last_issued': sequence},
            conflictAlgorithm: ConflictAlgorithm.replace);
        await session.audit(
            txn, 'COMMERCIAL_DOCUMENT_ISSUED', kind.name, source,
            details: {'number': document.number});
        return document;
      });

  Future<BusinessIdentity> _identity(DatabaseExecutor db) async {
    final rows = await db
        .query('qsm_settings', where: 'key = ?', whereArgs: [_identityKey]);
    if (rows.isEmpty) return const BusinessIdentity();
    return BusinessIdentity.fromJson(
        jsonDecode(rows.single['value'] as String) as Map<String, dynamic>);
  }

  Future<_DocumentContents> _invoice(
      DatabaseExecutor db, String id, String currency) async {
    final sales = await db.rawQuery('''
      SELECT d.*, c.name AS customer, c.address, c.tax_number
      FROM sales_documents d LEFT JOIN customers c ON c.id = d.customer_id
      WHERE d.id = ? AND d.document_type = 'SALE' AND d.status = 'VALIDATED'
    ''', [id]);
    if (sales.isEmpty) throw StateError('Choisir une vente validée.');
    final sale = sales.single;
    final lines = await db.rawQuery('''
      SELECT l.*, p.name, p.sku, p.unit FROM sales_document_lines l
      JOIN products p ON p.id = l.product_id
      WHERE l.document_id = ? ORDER BY l.rowid
    ''', [id]);
    if (lines.isEmpty)
      throw StateError('La vente doit contenir au moins un article.');
    final accountCredit = (await db.rawQuery('''
      SELECT COALESCE(SUM(amount_minor),0) AS amount FROM consignment_account_entries
      WHERE sale_id = ? AND entry_type = 'apply'
    ''', [id])).single['amount'] as int;
    return (
      fields: {
        'Vente': sale['document_number'] as String,
        'Date de vente': _date(sale['validated_at'] ?? sale['document_date']),
        if (SaleTariff.fromCode(sale['pricing_tier']) case final tariff?)
          'Tarif': tariff.label,
        'Client': sale['customer'] as String? ?? 'Client de passage',
        if (_text(sale['address']) case final String address)
          'Adresse': address,
        if (_text(sale['tax_number']) case final String taxId)
          'IFU client': taxId,
      },
      columns: [
        'Article',
        'Quantité',
        'Prix unit.',
        'Remise',
        'TVA',
        'Montant'
      ],
      lines: [
        for (final line in lines)
          [
            "${line['sku']} - ${line['name']}",
            "${_quantity(line['entered_quantity'] ?? line['quantity'])} ${line['entered_unit'] ?? line['unit']}",
            '${formatAmount(_minor(line['entered_unit_price'] ?? line['unit_price']))} $currency',
            '${_quantity(line['discount_rate'])} %',
            '${_quantity(line['tax_rate'])} %',
            '${formatAmount(_minor(line['line_total']))} $currency',
          ],
      ],
      totals: {
        'Sous-total': _minor(sale['subtotal']),
        'Remises': _minor(sale['discount_total']),
        'Taxes': _minor(sale['tax_total']),
        if (_minor(sale['consignment_total']) > 0)
          'Consignes contenants': _minor(sale['consignment_total']),
        if (accountCredit > 0) 'Crédit consigne appliqué': -accountCredit,
        'Total': _minor(sale['grand_total']),
      },
    );
  }

  Future<_DocumentContents> _receipt(DatabaseExecutor db, String id) async {
    final share = await hasSharedCredit(db);
    final payments = await db.rawQuery('''
      SELECT t.*, r.name AS register_name,
        ${share ? 'COALESCE(d.document_number, b.reference)' : 'd.document_number'} AS sale_number,
        c.name AS customer
      FROM cash_transactions t
      JOIN cash_registers r ON r.id = t.cash_register_id
      LEFT JOIN sales_documents d ON d.id = t.sale_id
      ${share ? 'LEFT JOIN qsm_store_credits b ON b.id = t.store_credit_id' : ''}
      LEFT JOIN customers c ON c.id = COALESCE(t.customer_id, d.customer_id)
      WHERE t.id = ? AND t.transaction_type = 'payment'
    ''', [id]);
    if (payments.isEmpty) throw StateError('Choisir un paiement enregistré.');
    final payment = payments.single;
    return (
      fields: {
        'Date du paiement': _date(payment['created_at']),
        'Caisse': payment['register_name'] as String,
        'Payeur': payment['customer'] as String? ?? 'Client de passage',
        if (_text(payment['sale_number']) case final String sale) 'Vente': sale,
        'Mode de paiement': paymentMethods[payment['payment_method']] ??
            payment['payment_method'] as String,
        if (_text(payment['reference']) case final String reference)
          'Référence de paiement': reference,
      },
      columns: const <String>[],
      lines: const <List<String>>[],
      totals: {'Montant reçu': payment['amount_minor'] as int},
    );
  }

  Future<_DocumentContents> _creditNote(
      DatabaseExecutor db, String id, String currency) async {
    final returns = await db.rawQuery('''
      SELECT r.*, d.document_number AS sale_number, c.name AS customer,
        p.name, p.sku, p.unit, issued.sequence AS invoice_sequence
      FROM sale_returns r JOIN sales_document_lines l ON l.id = r.sale_line_id
      JOIN sales_documents d ON d.id = l.document_id
      JOIN products p ON p.id = l.product_id
      LEFT JOIN customers c ON c.id = d.customer_id
      LEFT JOIN commercial_documents issued
        ON issued.kind = 'invoice' AND issued.source_id = d.id
      WHERE r.id = ?
    ''', [id]);
    if (returns.isEmpty)
      throw StateError('Choisir un retour client enregistré.');
    final returned = returns.single;
    return (
      fields: {
        'Retour': returned['number'] as String,
        'Date du retour': _date(returned['created_at']),
        'Vente': returned['sale_number'] as String,
        if (returned['invoice_sequence'] case final int sequence)
          'Facture': 'FAC-${sequence.toString().padLeft(6, '0')}',
        'Client': returned['customer'] as String? ?? 'Client de passage',
        'Motif': returned['reason'] as String,
      },
      columns: ['Article', 'Quantité', 'Montant'],
      lines: [
        [
          "${returned['sku']} - ${returned['name']}",
          "${_quantity(returned['quantity'])} ${returned['unit']}",
          '${formatAmount(returned['credit_minor'] as int)} $currency',
        ],
      ],
      totals: {
        'Montant de l’avoir': returned['credit_minor'] as int,
        'Remboursé': returned['refund_minor'] as int,
      },
    );
  }

  Future<_DocumentContents> _consignmentReturn(
      DatabaseExecutor db, String id, String currency) async {
    final rows = await db.rawQuery('''
      SELECT r.*, c.unit_name, d.document_number AS sale_number,
        customer.name AS customer, p.name AS product_name, p.sku,
        t.payment_method
      FROM sale_consignment_returns r
      JOIN sale_consignment_lines c ON c.id = r.consignment_line_id
      JOIN sales_document_lines l ON l.id = c.sale_line_id
      JOIN sales_documents d ON d.id = l.document_id
      JOIN products p ON p.id = l.product_id
      LEFT JOIN customers customer ON customer.id = d.customer_id
      LEFT JOIN cash_transactions t ON t.id = r.cash_transaction_id
      WHERE r.id = ?
    ''', [id]);
    if (rows.isEmpty) {
      throw StateError('Choisir un retour de consigne enregistré.');
    }
    final returned = rows.single;
    final creditMinor = returned['credit_minor'] as int? ?? 0;
    final writeoffMinor = returned['writeoff_minor'] as int? ?? 0;
    final settlement = switch (returned['settlement']) {
      'cash' => 'Remboursé en argent',
      'account' when creditMinor > 0 && writeoffMinor > 0 =>
        'Crédit client et dette déduite',
      'account' when writeoffMinor > 0 => 'Dette déduite',
      'account' when creditMinor > 0 => 'Crédit client',
      'account' => 'Retour au compte client',
      'writeoff' => 'Déduit du solde impayé',
      _ => 'Retour de consigne',
    };
    return (
      fields: {
        'Date du retour': _date(returned['created_at']),
        'Vente': returned['sale_number'] as String,
        'Client': returned['customer'] as String? ?? 'Client de passage',
        'Contenant': '${returned['sku']} · ${returned['product_name']} · ${returned['unit_name']}',
        'Règlement': settlement,
        if (returned['payment_method'] case final String method)
          'Moyen de remboursement': paymentMethods[method] ?? method,
        if (creditMinor > 0)
          'Crédit client créé': '${formatAmount(creditMinor)} $currency',
        if (writeoffMinor > 0)
          'Dette déduite': '${formatAmount(writeoffMinor)} $currency',
        'Motif': returned['reason'] as String,
      },
      columns: ['Contenant', 'Quantité rendue', 'Montant'],
      lines: [
        [
          '${returned['product_name']} · ${returned['unit_name']}',
          _quantity(returned['quantity']),
          '${formatAmount(returned['amount_minor'] as int)} $currency',
        ],
      ],
      totals: {'Montant du retour': returned['amount_minor'] as int},
    );
  }

  static String? _text(Object? value) =>
      value is String && value.trim().isNotEmpty ? value : null;

  static String _date(Object? value) {
    final day = DateTime.tryParse(value?.toString() ?? '');
    return day == null ? '—' : day.toIso8601String().substring(0, 10);
  }

  static int _minor(Object? amount) => amountInMinorUnits(amount as num);

  static String _quantity(Object? value) =>
      (value as num).toString().replaceFirst(RegExp(r'\.0$'), '');
}
