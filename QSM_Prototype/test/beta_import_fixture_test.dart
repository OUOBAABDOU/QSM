import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qsm/imports/import_file.dart';
import 'package:qsm/imports/import_model.dart';

void main() {
  test('Les fichiers de recette contiennent 100 références et le prix à corriger',
      () {
    ImportSheet readSheet(String name) {
      final file = File('../docs/recette_beta/$name');
      return readImportWorkbook(name, file.readAsBytesSync()).sheets.single;
    }

    final valid = readSheet('produits_100_valides.csv');
    final invalid = readSheet('produits_100_une_erreur.csv');
    final validColumns = suggestImportColumns(ImportKind.products, valid);
    final invalidColumns = suggestImportColumns(ImportKind.products, invalid);
    final reference = validColumns[ImportField.reference]!;
    final price = invalidColumns[ImportField.salePrice]!;

    expect(valid.rows, hasLength(100));
    expect(invalid.rows, hasLength(100));
    expect(valid.rows.map((row) => row.values[reference]).toSet(), hasLength(100));
    expect(invalid.rows.where((row) => num.tryParse(row.values[price]) == null)
        .map((row) => row.number), [51]);
  });
}
