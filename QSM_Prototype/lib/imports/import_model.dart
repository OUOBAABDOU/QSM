const manageImportsPermission = 'imports.manage';

enum ImportField {
  reference('Référence',
      ['sku', 'ref', 'référence sku', 'référence produit', 'code produit']),
  code(
      'Code', ['code contact', 'code client', 'code fournisseur', 'référence']),
  name('Nom', [
    'désignation',
    'libellé',
    'nom du produit',
    'nom du contact',
    'raison sociale'
  ]),
  barcode('Code-barres', ['barcode', 'ean', 'gtin']),
  unit('Unité', ['unité de stock', 'unité de mesure']),
  category('Catégorie', ['famille']),
  purchasePrice('Prix d’achat', ['prix achat', 'coût d’achat', 'pa']),
  salePrice('Prix de vente', ['prix vente', 'pv']),
  wholesalePrice('Prix de gros', ['prix gros', 'tarif gros']),
  professionalPrice(
      'Prix professionnel', ['prix pro', 'tarif pro', 'tarif professionnel']),
  minimumStock('Stock minimum', ['seuil', 'seuil minimum', 'stock min']),
  description('Description', ['note', 'notes']),
  contactType('Type de contact', ['type', 'nature']),
  phone('Téléphone', ['téléphone mobile', 'tel', 'contact téléphonique']),
  email('E-mail', ['courriel', 'adresse mail', 'mail']),
  address('Adresse', ['adresse postale']),
  location('Emplacement', ['code emplacement', 'magasin', 'dépôt']),
  quantity('Quantité', ['quantité initiale', 'stock initial', 'qte']);

  const ImportField(this.label, this.aliases);

  final String label;
  final List<String> aliases;
}

enum ImportKind {
  products('Produits', ['products.manage']),
  customers('Clients', ['contacts.manage', 'customers.manage']),
  suppliers('Fournisseurs', ['contacts.manage', 'suppliers.manage']),
  openingStock('Stock initial', ['stock.adjust']);

  const ImportKind(this.label, this.permissions);

  final String label;
  final List<String> permissions;

  List<ImportField> get requiredFields => switch (this) {
        products => [ImportField.reference, ImportField.name, ImportField.unit],
        customers || suppliers => [ImportField.code, ImportField.name],
        openingStock => [
            ImportField.reference,
            ImportField.location,
            ImportField.quantity,
          ],
      };

  List<ImportField> get optionalFields => switch (this) {
        products => [
            ImportField.barcode,
            ImportField.category,
            ImportField.purchasePrice,
            ImportField.salePrice,
            ImportField.wholesalePrice,
            ImportField.professionalPrice,
            ImportField.minimumStock,
            ImportField.description,
          ],
        customers || suppliers => [
            ImportField.contactType,
            ImportField.phone,
            ImportField.email,
            ImportField.address,
            ImportField.description,
          ],
        openingStock => [],
      };

  Iterable<ImportField> get fields => [...requiredFields, ...optionalFields];
}

String importLabelKey(String value) {
  var result = value.toLowerCase();
  const accented = {
    'àáâäã': 'a',
    'èéêë': 'e',
    'ìíîï': 'i',
    'òóôöõ': 'o',
    'ùúûü': 'u',
    'ç': 'c',
    'œ': 'oe',
    '²': '2',
    '³': '3',
  };
  for (final entry in accented.entries) {
    result = result.replaceAll(RegExp('[${entry.key}]'), entry.value);
  }
  return result.replaceAll(RegExp('[^a-z0-9]'), '');
}

class ImportRow {
  ImportRow(this.number, Iterable<String> values,
      {Iterable<int> invalidCells = const []})
      : values = List.unmodifiable(values),
        invalidCells = Set.unmodifiable(invalidCells);

  final int number;
  final List<String> values;
  final Set<int> invalidCells;

  bool get isEmpty =>
      invalidCells.isEmpty && values.every((value) => value.trim().isEmpty);

  String cell(int? column) =>
      column != null && column >= 0 && column < values.length
          ? values[column].trim()
          : '';
}

class ImportSheet {
  ImportSheet(this.name, this.header, Iterable<ImportRow> rows)
      : rows = List.unmodifiable(rows);

  final String name;
  final ImportRow header;
  final List<ImportRow> rows;
}

class ImportWorkbook {
  ImportWorkbook(this.fileName, Iterable<ImportSheet> sheets)
      : sheets = List.unmodifiable(sheets);

  final String fileName;
  final List<ImportSheet> sheets;
}

Map<ImportField, int> suggestImportColumns(ImportKind kind, ImportSheet sheet) {
  final headers = sheet.header.values.map(importLabelKey).toList();
  final columns = <ImportField, int>{};
  final used = <int>{};
  for (final field in kind.fields) {
    final aliases = {field.label, ...field.aliases}.map(importLabelKey).toSet();
    final matches = [
      for (var i = 0; i < headers.length; i++)
        if (aliases.contains(headers[i]) && !used.contains(i)) i,
    ];
    if (matches.length == 1) {
      columns[field] = matches.single;
      used.add(matches.single);
    }
  }
  return columns;
}

class ImportSelection {
  ImportSelection({
    required this.kind,
    required this.fileName,
    required this.sheet,
    required Map<ImportField, int> columns,
  }) : columns = Map.unmodifiable(columns);

  final ImportKind kind;
  final String fileName;
  final ImportSheet sheet;
  final Map<ImportField, int> columns;

  String value(ImportRow row, ImportField field) => row.cell(columns[field]);
}

class ImportIssue {
  const ImportIssue(this.line, this.message, {this.field});

  final int line;
  final String message;
  final ImportField? field;

  @override
  String toString() =>
      'Ligne $line${field == null ? '' : ' · ${field!.label}'} · $message';
}

class ImportReview {
  ImportReview({
    required this.count,
    required this.ignored,
    required Iterable<ImportIssue> issues,
  }) : issues = List.unmodifiable(issues);

  final int count;
  final int ignored;
  final List<ImportIssue> issues;

  bool get canApply => issues.isEmpty && count > 0;
}
