import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:qsm/data/app_database.dart';
import 'package:qsm/data/product_repository.dart';
import 'package:qsm/data/security_repository.dart';
import 'package:qsm/data/stock_repository.dart';
import 'package:qsm/imports/import_file.dart';
import 'package:qsm/imports/import_model.dart';
import 'package:qsm/imports/import_repository.dart';
import 'package:sqflite/sqflite.dart';

const _password = 'Compte d’essai QSM import';
const _store = 'location_store_main';

class _Documents extends PathProviderPlatform {
  _Documents(this.root);

  final Directory root;

  @override
  Future<String?> getApplicationDocumentsPath() async => root.path;
}

ImportSelection _csv(ImportKind kind, String data,
    {String name = 'import.csv'}) {
  final workbook =
      readImportWorkbook(name, Uint8List.fromList(utf8.encode(data)));
  final sheet = workbook.sheets.single;
  return ImportSelection(
    kind: kind,
    fileName: name,
    sheet: sheet,
    columns: suggestImportColumns(kind, sheet),
  );
}

Uint8List _workbook() {
  const workbookNs =
      'http://schemas.openxmlformats.org/spreadsheetml/2006/main';
  const officeRel =
      'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
  const packageRel =
      'http://schemas.openxmlformats.org/package/2006/relationships';
  final parts = <String, String>{
    '[Content_Types].xml': '''
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
  <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
  <Default Extension="xml" ContentType="application/xml"/>
  <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>
  <Override PartName="/xl/sharedStrings.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sharedStrings+xml"/>
  <Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>
  <Override PartName="/xl/worksheets/sheet2.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>
</Types>''',
    '_rels/.rels': '''
<Relationships xmlns="$packageRel">
  <Relationship Id="main" Type="$officeRel/officeDocument" Target="xl/workbook.xml"/>
</Relationships>''',
    'xl/workbook.xml': '''
<workbook xmlns="$workbookNs" xmlns:r="$officeRel"><sheets>
  <sheet name="Produits" sheetId="1" r:id="sheetA"/>
  <sheet name="Stock" sheetId="2" r:id="sheetB"/>
</sheets></workbook>''',
    'xl/_rels/workbook.xml.rels': '''
<Relationships xmlns="$packageRel">
  <Relationship Id="sheetA" Type="$officeRel/worksheet" Target="worksheets/sheet1.xml"/>
  <Relationship Id="sheetB" Type="$officeRel/worksheet" Target="/xl/worksheets/sheet2.xml"/>
  <Relationship Id="strings" Type="$officeRel/sharedStrings" Target="sharedStrings.xml"/>
</Relationships>''',
    'xl/sharedStrings.xml': '''
<sst xmlns="$workbookNs"><si><t>Référence</t></si><si><t>00058</t></si>
<si><r><t>Boîte </t></r><r><t>bleue</t></r></si></sst>''',
    'xl/worksheets/sheet1.xml': '''
<worksheet xmlns="$workbookNs"><sheetData>
  <row r="2"><c r="A2" t="s"><v>0</v></c><c r="C2" t="inlineStr"><is><t>Nom</t></is></c><c r="D2" t="inlineStr"><is><t>Unité</t></is></c><c r="E2" t="inlineStr"><is><t>Prix de vente</t></is></c></row>
  <row r="6"><c r="A6" t="s"><v>1</v></c><c r="C6" t="s"><v>2</v></c><c r="D6" t="inlineStr"><is><t>boîte</t></is></c><c r="E6"><f>5+5</f><v>10</v></c></row>
  <row r="7"><c r="A7" t="inlineStr"><is><t>REF-2</t></is></c><c r="C7" t="inlineStr"><is><t>Produit</t></is></c><c r="D7" t="inlineStr"><is><t>sac</t></is></c><c r="E7"><f>5+5</f><v/></c></row>
</sheetData></worksheet>''',
    'xl/worksheets/sheet2.xml': '''
<worksheet xmlns="$workbookNs"><sheetData><row r="1">
  <c r="A1" t="inlineStr"><is><t>Emplacement</t></is></c>
</row></sheetData></worksheet>''',
  };
  final archive = Archive();
  for (final part in parts.entries) {
    archive.addFile(ArchiveFile.string(part.key, part.value));
  }
  return ZipEncoder().encodeBytes(archive);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('CSV Excel, zéros initiaux, guillemets et lignes multilignes', () {
    final input = _csv(
      ImportKind.products,
      '\uFEFFsep=;\r\nRéférence;Désignation;Unité;Prix de vente;Description\r\n'
      '00012;"Ciment; gris";SAC;1 200,50;"Ligne 1\r\nLigne 2"\r\n'
      '\r\n'
      '00013;"Seau ""Pro""";pièce;450;Stock\r\n',
    );
    expect(input.sheet.header.number, 2);
    expect(input.sheet.rows.map((row) => row.number), [3, 6]);
    final first = input.sheet.rows.first;
    expect(input.value(first, ImportField.reference), '00012');
    expect(input.value(first, ImportField.name), 'Ciment; gris');
    expect(input.value(first, ImportField.description), 'Ligne 1\nLigne 2');
    expect(input.value(input.sheet.rows.last, ImportField.name), 'Seau "Pro"');
    expect(
      () => _csv(ImportKind.products, 'Nom;Unité\n"guillemet ouvert;sac'),
      throwsFormatException,
    );
  });

  test('XLSX à deux feuilles avec chaînes partagées et cellules creuses', () {
    final workbook = readImportWorkbook('QSM.XLSX', _workbook());
    expect(workbook.sheets.map((sheet) => sheet.name), ['Produits', 'Stock']);
    final sheet = workbook.sheets.first;
    expect(sheet.header.values,
        ['Référence', '', 'Nom', 'Unité', 'Prix de vente']);
    expect(sheet.rows.map((row) => row.number), [6, 7]);
    expect(
        sheet.rows.first.values, ['00058', '', 'Boîte bleue', 'boîte', '10']);
    expect(sheet.rows.last.invalidCells, {4});
  });

  group('Import vers la base locale', () {
    late PathProviderPlatform previous;
    late Directory root;
    late Database db;
    late QsmSession owner;

    setUp(() async {
      previous = PathProviderPlatform.instance;
      root = await Directory.systemTemp.createTemp('qsm-import-test-');
      PathProviderPlatform.instance = _Documents(root);
      await AppDatabase.instance.initialize();
      db = AppDatabase.instance.db;
      final security = SecurityRepository(db);
      await security.createOwner(
        username: 'owner',
        displayName: 'Propriétaire import',
        password: _password,
      );
      owner = (await security.login('owner', _password, platform: 'test'))!;
    });

    tearDown(() async {
      PathProviderPlatform.instance = previous;
      if (db.isOpen) await db.close();
      await root.delete(recursive: true);
    });

    test('Aperçu Excel, erreurs de cellule et validation du catalogue',
        () async {
      final imports = ImportRepository(owner);
      final file = readImportWorkbook('QSM.xlsx', _workbook());
      final sheet = file.sheets.first;
      final mapping = suggestImportColumns(ImportKind.products, sheet);
      ImportSelection selection(ImportSheet target) => ImportSelection(
          kind: ImportKind.products,
          fileName: file.fileName,
          sheet: target,
          columns: mapping);
      final invalid = await imports.preview(selection(sheet));
      expect(invalid.issues.single.line, 7);
      expect(invalid.issues.single.field, ImportField.salePrice);
      expect(invalid.canApply, isFalse);
      expect(await db.query('products'), isEmpty);

      final valid =
          selection(ImportSheet(sheet.name, sheet.header, [sheet.rows.first]));
      expect((await imports.preview(valid)).canApply, isTrue);
      expect(await db.query('products'), isEmpty);
      expect((await imports.apply(valid)).count, 1);
      final product = (await db.query('products')).single;
      expect(product['sku'], '00058');
      expect(product['sale_price'], 10);
      expect(product['wholesale_price'], isNull);
      expect(product['professional_price'], isNull);
      expect(product['unit'], 'boîte');
    });

    test('Doublons et revalidation si le catalogue a changé', () async {
      final imports = ImportRepository(owner);
      final duplicate = _csv(ImportKind.products,
          'Référence;Nom;Unité\nA;Premier;sac\na;Autre;sac\n');
      expect((await imports.preview(duplicate)).issues.single.line, 3);
      expect((await imports.apply(duplicate)).canApply, isFalse);
      expect(await db.query('products'), isEmpty);

      final stale = _csv(
          ImportKind.products,
          'Référence;Désignation;Unité;Prix de vente;Catégorie\n'
          'A;Ciment;sac;1 200,50;Nouvelle gamme\nB;Seau;pièce;10;Nouvelle gamme\n');
      expect((await imports.preview(stale)).count, 2);
      await ProductRepository().save(
          sku: 'b',
          name: 'Article existant',
          unit: 'pièce',
          purchasePrice: 1,
          salePrice: 2,
          minStock: 0);
      expect((await imports.apply(stale)).issues.single.line, 3);
      expect((await db.query('products')).single['sku'], 'b');
      expect(
          await db.query('categories',
              where: 'name = ?', whereArgs: ['Nouvelle gamme']),
          isEmpty);
    });

    test('L’import respecte les unités actives de l’activité', () async {
      await db.update('activity_units', {'active': 0},
          where: 'name = ?', whereArgs: ['casier']);
      final imports = ImportRepository(owner);
      final activeUnit = _csv(ImportKind.products,
          'Référence;Nom;Unité\nBOI-1;Boisson test;canette\n');
      expect((await imports.preview(activeUnit)).canApply, isTrue);

      final inactiveUnit = _csv(ImportKind.products,
          'Référence;Nom;Unité\nBOI-2;Casier test;casier\n');
      expect((await imports.preview(inactiveUnit)).issues, hasLength(1));
    });

    test('Une erreur d’écriture annule toutes les lignes et les catégories',
        () async {
      final imports = ImportRepository(owner);
      final input = _csv(
          ImportKind.products,
          'Référence;Nom;Unité;Catégorie\nA;Premier;sac;Nouvelle gamme\n'
          'B;Deuxième;pièce;Nouvelle gamme\n');
      expect((await imports.preview(input)).canApply, isTrue);
      await db.execute('''
CREATE TRIGGER test_error BEFORE INSERT ON products WHEN NEW.sku = 'B'
BEGIN SELECT RAISE(ABORT, 'erreur simulée'); END;''');
      final result = await imports.apply(input);
      expect(result.issues.single.line, 3);
      expect(await db.query('products'), isEmpty);
      expect(
          await db.query('categories',
              where: 'name = ?', whereArgs: ['Nouvelle gamme']),
          isEmpty);
    });

    test('Clients, fournisseurs, mouvements initiaux et journal', () async {
      final imports = ImportRepository(owner);
      final customer = _csv(ImportKind.customers,
          'Code client;Nom;Téléphone;Adresse\nC-01;Client test;07000000;Adresse test',
          name: 'clients.csv');
      final supplier = _csv(ImportKind.suppliers,
          'Code fournisseur;Nom;Type\nF-01;Fournisseur test;Entreprise');
      expect((await imports.apply(customer)).count, 1);
      expect((await imports.apply(supplier)).count, 1);
      expect((await db.query('customers')).single['phone'], '07000000');
      expect((await db.query('suppliers')).single['code'], 'F-01');

      final products = _csv(
          ImportKind.products,
          'Référence;Nom;Unité;Catégorie;Prix de vente;Prix de gros;Prix professionnel\n'
          'A;Ciment;SAC;Matériaux tests;1 200,50;1 000,25;0');
      expect((await imports.apply(products)).count, 1);
      final product = (await db.query('products')).single;
      expect(product['sale_price'], 1200.5);
      expect(product['wholesale_price'], 1000.25);
      expect(product['professional_price'], 0);
      final category = (await db.query('categories',
              where: 'id = ?', whereArgs: [product['category_id']]))
          .single;
      expect(category['name'], 'Matériaux tests');

      final opening = _csv(ImportKind.openingStock,
          'Référence;Emplacement;Quantité\nA;MAG-01;3,5\nA;Dépôt principal;0');
      final review = await imports.apply(opening);
      expect(review.ignored, 1);
      expect(await StockRepository().balance(product['id'] as String, _store),
          3.5);
      final movement = (await db.query('stock_movements')).single;
      expect(movement['movement_type'], 'OPENING');
      expect(movement['reference'], startsWith('IMP-'));
      expect((await imports.apply(opening)).issues.single.field,
          ImportField.quantity);
      expect(await db.query('stock_movements'), hasLength(1));
      final applied = await db.query('qsm_audit_log',
          where: "action = 'IMPORT_APPLIED' AND actor_user_id = ?",
          whereArgs: [owner.userId]);
      expect(applied, hasLength(4));
      expect(applied.first['details_json'], contains('clients.csv'));
      expect((await owner.repository.verifyAudit(owner)).invalidEvent, isNull);
    });

    test('Un droit d’import seul ne permet pas d’écrire le domaine', () async {
      final security = owner.repository;
      await security.createEmployee(owner,
          username: 'lecteur',
          displayName: 'Lecteur import',
          password: _password,
          role: 'VIEWER');
      await security.setRolePermission(
          owner, 'VIEWER', manageImportsPermission, true);
      final reader =
          (await security.login('lecteur', _password, platform: 'test'))!;
      final repository = ImportRepository(reader);
      final selection =
          _csv(ImportKind.products, 'Référence;Nom;Unité\nA;Article;sac');
      expect(repository.canImport(ImportKind.products), isFalse);
      await expectLater(repository.preview(selection), throwsStateError);
      await expectLater(repository.apply(selection), throwsStateError);
      expect(await db.query('products'), isEmpty);
    });
  });
}
