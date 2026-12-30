import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../data/contacts_repository.dart';
import '../data/mobile_store_scope.dart';
import '../data/product_repository.dart';
import '../data/security_repository.dart';
import '../data/stock_ledger.dart';
import '../models/product.dart';
import 'import_model.dart';

typedef _Write = Future<void> Function(String reference);
typedef _PrepareRow = _Write? Function(_Values row);
typedef _ImportPlan = ({
  ImportReview review,
  List<({int line, _Write write})> writes,
});

class ImportRepository {
  ImportRepository(this.session);

  final QsmSession session;
  Database get _db => session.repository.db;

  bool canImport(ImportKind kind) =>
      session.can(manageImportsPermission) &&
      kind.permissions.every(session.can);

  Future<void> checkAccess(ImportKind kind) => _authorize(kind, _db);

  Future<void> _authorize(ImportKind kind, DatabaseExecutor executor) async {
    await session.check(manageImportsPermission, executor: executor);
    for (final permission in kind.permissions) {
      await session.check(permission, executor: executor);
    }
  }

  Future<ImportReview> preview(ImportSelection selection) =>
      _db.transaction((txn) async {
        await _authorize(selection.kind, txn);
        final plan = await _prepare(txn, selection);
        if (plan.review.issues.isNotEmpty) {
          await _audit(txn, selection, plan.review);
        }
        return plan.review;
      });

  Future<ImportReview> apply(ImportSelection selection) async {
    try {
      return await _db.transaction((txn) async {
        await _authorize(selection.kind, txn);
        if ({ImportKind.products, ImportKind.openingStock}
            .contains(selection.kind)) {
          await MobileStoreScope.requireStandaloneStock(txn, 'Cet import');
        }
        final plan = await _prepare(txn, selection);
        if (!plan.review.canApply) {
          if (plan.review.issues.isNotEmpty) {
            await _audit(txn, selection, plan.review);
          }
          return plan.review;
        }

        final reference = 'IMP-${const Uuid().v4()}';
        for (final row in plan.writes) {
          try {
            await row.write(reference);
          } on DatabaseException {
            throw _ImportWriteFailure(row.line);
          }
        }
        await _authorize(selection.kind, txn);
        await _audit(txn, selection, plan.review, reference: reference);
        return plan.review;
      });
    } on _ImportWriteFailure catch (error) {
      final review = ImportReview(count: 0, ignored: 0, issues: [
        ImportIssue(error.line,
            'L’écriture a échoué. L’ensemble de l’import a été annulé.'),
      ]);
      await _db.transaction((txn) async {
        await _authorize(selection.kind, txn);
        await _audit(txn, selection, review);
      });
      return review;
    }
  }

  Future<void> recordUnreadableFile(ImportKind kind, String fileName) =>
      _db.transaction((txn) async {
        await _authorize(kind, txn);
        await session
            .audit(txn, 'IMPORT_REJECTED', 'data_import', null, details: {
          'file': path.basename(fileName),
          'kind': kind.name,
          'errors': 1,
          'reason': 'Fichier illisible',
        });
      });

  Future<void> _audit(
          Transaction txn, ImportSelection selection, ImportReview review,
          {String? reference}) =>
      session.audit(
        txn,
        reference == null ? 'IMPORT_REJECTED' : 'IMPORT_APPLIED',
        'data_import',
        reference,
        details: {
          'file': path.basename(selection.fileName),
          'sheet': selection.sheet.name,
          'kind': selection.kind.name,
          'rows': selection.sheet.rows.length,
          'written': reference == null ? 0 : review.count,
          'ignored': review.ignored,
          'errors': review.issues.length,
          'examples':
              review.issues.take(20).map((issue) => issue.toString()).toList(),
        },
      );

  Future<_ImportPlan> _prepare(
      Transaction txn, ImportSelection selection) async {
    final issues = <ImportIssue>[];
    final writes = <({int line, _Write write})>[];
    final used = <int>{};
    final header = selection.sheet.header;
    for (final field in selection.kind.fields) {
      final column = selection.columns[field];
      if (column == null) {
        if (selection.kind.requiredFields.contains(field)) {
          issues.add(
              ImportIssue(header.number, 'Choisis une colonne.', field: field));
        }
      } else if (column < 0 || column >= header.values.length) {
        issues.add(
            ImportIssue(header.number, 'Colonne introuvable.', field: field));
      } else if (!used.add(column)) {
        issues.add(ImportIssue(
            header.number, 'Cette colonne est déjà associée à un autre champ.',
            field: field));
      } else if (header.invalidCells.contains(column)) {
        issues.add(ImportIssue(header.number, 'En-tête Excel illisible.',
            field: field));
      }
    }
    if (selection.sheet.rows.isEmpty) {
      issues.add(ImportIssue(header.number, 'Aucune donnée après l’en-tête.'));
    }
    if (issues.isNotEmpty) {
      return (
        review: ImportReview(count: 0, ignored: 0, issues: issues),
        writes: writes
      );
    }

    final prepareRow = switch (selection.kind) {
      ImportKind.products => await _products(txn),
      ImportKind.customers => await _contacts(txn, customer: true),
      ImportKind.suppliers => await _contacts(txn, customer: false),
      ImportKind.openingStock => await _openingStock(txn),
    };
    var ignored = 0;
    for (final row in selection.sheet.rows) {
      final values = _Values(selection, row, issues);
      for (final entry in selection.columns.entries) {
        if (row.invalidCells.contains(entry.value)) {
          values.issue(
              entry.key, 'Cellule Excel en erreur ou formule sans résultat.');
        }
      }
      for (final field in selection.kind.requiredFields) {
        if (values.text(field).isEmpty) {
          values.issue(field, 'Valeur obligatoire.');
        }
      }
      if (!values.valid) continue;
      final write = prepareRow(values);
      if (!values.valid) continue;
      if (write == null) {
        ignored++;
      } else {
        writes.add((line: row.number, write: write));
      }
    }
    return (
      review:
          ImportReview(count: writes.length, ignored: ignored, issues: issues),
      writes: writes,
    );
  }

  Future<_PrepareRow> _products(Transaction txn) async {
    final products = await txn.query('products', columns: ['sku', 'barcode']);
    final references = {
      for (final product in products) _key(product['sku'] as String)
    };
    final barcodes = {
      for (final product in products)
        if (product['barcode'] case final String barcode) _key(barcode),
    };
    final categories = {
      for (final category
          in await txn.query('categories', columns: ['id', 'name']))
        _key(category['name'] as String): category['id'] as String,
    };
    final unitTable = await txn.rawQuery('''
      SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'activity_units'
    ''');
    final configuredUnits = unitTable.isEmpty
        ? productUnits
        : [
            for (final row in await txn.query('activity_units',
                columns: ['name'], where: 'active = 1', orderBy: 'name'))
              row['name'] as String,
          ];
    final units = {
      for (final unit in configuredUnits) importLabelKey(unit): unit
    };
    final fileReferences = <String>{};
    final fileBarcodes = <String>{};
    final repository = ProductRepository(executor: txn);
    return (row) {
      const field = ImportField.reference;
      final sku = row.text(field);
      final barcode = row.optional(ImportField.barcode);
      final unit = units[importLabelKey(row.text(ImportField.unit))];
      final purchasePrice = row.number(ImportField.purchasePrice);
      final salePrice = row.number(ImportField.salePrice);
      final wholesale = row.optionalNumber(ImportField.wholesalePrice);
      final professional = row.optionalNumber(ImportField.professionalPrice);
      final minimum = row.number(ImportField.minimumStock);
      row.checkDuplicate(field, sku, references, fileReferences);
      if (barcode != null) {
        row.checkDuplicate(
            ImportField.barcode, barcode, barcodes, fileBarcodes);
      }
      if (unit == null) {
        row.issue(ImportField.unit,
            'Unité inconnue. Unités autorisées : ${configuredUnits.join(', ')}.');
        return null;
      }
      final category = row.optional(ImportField.category);
      return (_) async {
        String? categoryId;
        if (category != null) {
          final key = _key(category);
          categoryId =
              categories[key] ?? await repository.addCategory(category);
          categories[key] = categoryId;
        }
        await repository.save(
          sku: sku,
          barcode: barcode,
          name: row.text(ImportField.name),
          categoryId: categoryId,
          unit: unit,
          purchasePrice: purchasePrice,
          salePrice: salePrice,
          saleTariffs: wholesale == null && professional == null
              ? null
              : (wholesale: wholesale, professional: professional),
          minStock: minimum,
          description: row.optional(ImportField.description),
        );
      };
    };
  }

  Future<_PrepareRow> _contacts(Transaction txn,
      {required bool customer}) async {
    final partyCodes = await txn.query('qsm_parties', columns: ['party_code']);
    final codeColumn = customer ? 'customer_code' : 'code';
    final roleCodes = await txn
        .query(customer ? 'customers' : 'suppliers', columns: [codeColumn]);
    final existing = {
      for (final contact in partyCodes) _key(contact['party_code'] as String),
      for (final contact in roleCodes) _key(contact[codeColumn] as String),
    };
    final fileCodes = <String>{};
    final repository = ContactsRepository(session);
    return (row) {
      final code = row.text(ImportField.code);
      row.checkDuplicate(ImportField.code, code, existing, fileCodes);
      final type = switch (importLabelKey(row.text(ImportField.contactType))) {
        '' => customer ? 'PERSON' : 'COMPANY',
        'particulier' || 'personne' || 'person' || 'individual' => 'PERSON',
        'entreprise' || 'societe' || 'professionnel' || 'company' => 'COMPANY',
        _ => null,
      };
      if (type == null) {
        row.issue(
            ImportField.contactType, 'Utilise Particulier ou Entreprise.');
        return null;
      }
      return (_) async {
        await repository.createParty(
          code: code,
          name: row.text(ImportField.name),
          type: type,
          roles: {customer ? 'CUSTOMER' : 'SUPPLIER'},
          phone: row.optional(ImportField.phone),
          email: row.optional(ImportField.email),
          address: row.optional(ImportField.address),
          notes: row.optional(ImportField.description),
          transaction: txn,
        );
      };
    };
  }

  Future<_PrepareRow> _openingStock(Transaction txn) async {
    final products = {
      for (final product in await txn.query('products',
          columns: ['id', 'sku'], where: 'active = 1'))
        _key(product['sku'] as String): product['id'] as String,
    };
    final codes = <String, List<String>>{};
    final names = <String, List<String>>{};
    for (final location in await txn.query('stock_locations',
        columns: ['id', 'code', 'name'], where: 'active = 1')) {
      final id = location['id'] as String;
      (codes[_key(location['code'] as String)] ??= []).add(id);
      (names[importLabelKey(location['name'] as String)] ??= []).add(id);
    }
    final movements = await txn.rawQuery('''
      SELECT product_id, from_location_id AS location_id FROM stock_movements
      WHERE from_location_id IS NOT NULL
      UNION
      SELECT product_id, to_location_id AS location_id FROM stock_movements
      WHERE to_location_id IS NOT NULL
    ''');
    final existing = {
      for (final movement in movements)
        (movement['product_id'] as String, movement['location_id'] as String),
    };
    final fileKeys = <(String, String)>{};
    return (row) {
      final product = products[_key(row.text(ImportField.reference))];
      final location = row.text(ImportField.location);
      final matches = codes[_key(location)] ?? names[importLabelKey(location)];
      final quantity = row.number(ImportField.quantity);
      if (product == null) {
        row.issue(
            ImportField.reference, 'Produit inconnu ou archivé dans QSM.');
      }
      if (matches == null || matches.length != 1) {
        row.issue(
          ImportField.location,
          matches == null
              ? 'Emplacement inconnu ou inactif dans QSM.'
              : 'Plusieurs emplacements correspondent. Indique leur code exact.',
        );
      }
      if (product == null || matches == null || matches.length != 1) {
        return null;
      }
      final locationId = matches.single;
      final key = (product, locationId);
      if (!fileKeys.add(key)) {
        row.issue(ImportField.reference,
            'Ce produit est répété pour le même emplacement dans le fichier.');
      }
      if (quantity == 0) return null;
      if (existing.contains(key)) {
        row.issue(ImportField.quantity,
            'Cet emplacement a déjà des mouvements pour ce produit.');
      }
      return (reference) async {
        await StockLedger.deposit(
          txn,
          productId: product,
          locationId: locationId,
          portion: StockPortion(quantity),
          movement: 'OPENING',
          reference: reference,
          note: 'Import du stock initial · Ligne ${row.source.number}',
        );
      };
    };
  }
}

String _key(String text) => text.trim().toLowerCase();

final _decimalPattern = RegExp(
    r'^[+-]?(?:(?:\d{1,3}(?: \d{3})+|\d+)(?:[.,]\d*)?|[.,]\d+)(?:[eE][+-]?\d+)?$');

class _Values {
  _Values(this.selection, this.source, this.issues) : _start = issues.length;

  final ImportSelection selection;
  final ImportRow source;
  final List<ImportIssue> issues;
  final int _start;

  bool get valid => issues.length == _start;

  String text(ImportField field) => selection.value(source, field);

  String? optional(ImportField field) {
    final value = text(field);
    return value.isEmpty ? null : value;
  }

  double? optionalNumber(ImportField field) =>
      text(field).isEmpty ? null : number(field);

  double number(ImportField field) {
    final raw = text(field);
    if (raw.isEmpty) return 0;
    final normalized = raw.replaceAll('\u00a0', ' ').replaceAll('\u202f', ' ');
    final parsed = _decimalPattern.hasMatch(normalized)
        ? double.tryParse(normalized.replaceAll(' ', '').replaceAll(',', '.'))
        : null;
    if (parsed == null || !parsed.isFinite || parsed < 0) {
      issue(field, 'Saisis un nombre positif ou nul.');
      return 0;
    }
    return parsed;
  }

  void checkDuplicate(
      ImportField field, String value, Set<String> existing, Set<String> file) {
    final key = _key(value);
    if (existing.contains(key)) {
      issue(field, 'Cette valeur existe déjà dans QSM.');
    } else if (!file.add(key)) {
      issue(field, 'Cette valeur est répétée dans le fichier.');
    }
  }

  void issue(ImportField field, String message) =>
      issues.add(ImportIssue(source.number, message, field: field));
}

class _ImportWriteFailure implements Exception {
  const _ImportWriteFailure(this.line);
  final int line;
}
