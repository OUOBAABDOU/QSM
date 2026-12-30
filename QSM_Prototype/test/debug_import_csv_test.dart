import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:qsm/imports/import_file.dart';
import 'package:qsm/imports/import_model.dart';

void main() {
  test('Import du catalogue de quincaillerie en CSV français', () {
    const csv = 'Référence;Nom;Unité;Catégorie;Prix achat;Prix vente;Stock minimum\n'
        'FER-8;Fer à béton 8 mm;pièce;Matériaux;900;1400;20\n'
        'SAB-50;Sable de rivière;m³;Matériaux;15000;18000;5\n';
    final workbook = readImportWorkbook(
        'produits_quincaillerie.csv', Uint8List.fromList(utf8.encode(csv)));
    final sheet = workbook.sheets.single;
    final selection = ImportSelection(
        kind: ImportKind.products,
        fileName: 'produits_quincaillerie.csv',
        sheet: sheet,
        columns: suggestImportColumns(ImportKind.products, sheet));
    expect(sheet.rows, hasLength(2));
    expect(selection.value(sheet.rows.first, ImportField.reference), 'FER-8');
    expect(selection.value(sheet.rows.last, ImportField.name), 'Sable de rivière');
  });
}
