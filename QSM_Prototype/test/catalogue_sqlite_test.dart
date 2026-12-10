import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:path/path.dart' as p;
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:qsm/data/app_database.dart';
import 'package:qsm/data/product_repository.dart';
import 'package:qsm/main.dart' as qsm;
import 'package:qsm/screens/home_screen.dart';
import 'package:qsm/widgets/barcode_scan_button.dart';
import 'package:sqflite/sqflite.dart';

class _TestDocuments extends PathProviderPlatform {
  _TestDocuments(this.path);

  final String path;

  @override
  Future<String?> getApplicationDocumentsPath() async => path;
}

class _TestCamera extends MobileScannerPlatform {
  final captures = StreamController<BarcodeCapture>.broadcast();
  bool denyPermission = false;

  void report(List<String> codes) => captures.add(
        BarcodeCapture(barcodes: [
          for (final code in codes) Barcode(rawValue: code),
        ]),
      );

  @override
  Stream<BarcodeCapture> get barcodesStream => captures.stream;

  @override
  Stream<TorchState> get torchStateStream => const Stream.empty();

  @override
  Stream<double> get zoomScaleStateStream => const Stream.empty();

  @override
  Future<MobileScannerViewAttributes> start(StartOptions options) async {
    if (denyPermission) {
      throw const MobileScannerException(
        errorCode: MobileScannerErrorCode.permissionDenied,
      );
    }
    return const MobileScannerViewAttributes(
      cameraDirection: CameraFacing.back,
      currentTorchMode: TorchState.off,
      size: Size(480, 640),
    );
  }

  @override
  Widget buildCameraView() => const ColoredBox(color: Colors.black);

  @override
  Future<void> updateScanWindow(Rect? window) async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {}
}

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  final stopwatch = Stopwatch()..start();
  while (stopwatch.elapsed < const Duration(seconds: 7)) {
    await tester.pump(const Duration(milliseconds: 20));
    if (finder.evaluate().isNotEmpty) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
  }
  expect(finder, findsWidgets);
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pump();
}

Future<void> _fill(WidgetTester tester, String label, String value) async {
  final field = find.widgetWithText(TextFormField, label);
  await tester.ensureVisible(field);
  await tester.enterText(field, value);
  await tester.pump();
}

Future<void> _openProductForm(WidgetTester tester) async {
  await _tap(tester, find.text('Nouveau produit'));
  await tester.pumpAndSettle();
}

Finder _catalogueText(String text) =>
    find.descendant(of: find.byType(DataTable), matching: find.text(text));

Future<void> _createProduct(
  WidgetTester tester, {
  required String sku,
  required String name,
  required Finder afterSave,
}) async {
  await _openProductForm(tester);
  await _fill(tester, 'Référence / SKU *', sku);
  await _fill(tester, 'Désignation *', name);
  await _tap(tester, find.text('Enregistrer'));
  await _waitFor(tester, afterSave);
  await tester.pumpAndSettle();
}

void main() {
  late Directory documents;
  late PathProviderPlatform originalDocumentsProvider;
  Database? database;

  setUp(() {
    documents = Directory.systemTemp.createTempSync('qsm-catalogue-test-');
    originalDocumentsProvider = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _TestDocuments(documents.path);
    database = null;
  });

  tearDown(() async {
    PathProviderPlatform.instance = originalDocumentsProvider;
    final opened = database;
    if (opened != null && opened.isOpen) await opened.close();
    final dbFolder = Directory(p.join(documents.path, 'qsm'));
    if (dbFolder.existsSync()) {
      await databaseFactory
          .deleteDatabase(p.join(dbFolder.path, 'qsm_local.db'));
      dbFolder.deleteSync();
    }
    documents.deleteSync();
  });

  Future<void> startApp(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.runAsync(AppDatabase.instance.initialize);
    database = AppDatabase.instance.db;
    await tester.pumpWidget(const qsm.QsmApp(initialScreen: HomeScreen()));
    await _waitFor(tester, find.byType(Card));
    await _waitFor(tester, find.textContaining('Données enregistrées'));
    final ready = find.textContaining(
      RegExp(r'^Prototype local • [1-9]\d* catégorie'),
    );
    await _waitFor(tester, ready);
    expect(tester.takeException(), isNull);
  }

  Future<List<Map<String, Object?>>> products(WidgetTester tester) async {
    final rows = await tester.runAsync(
      () => database!.query('products', orderBy: 'sku'),
    );
    return rows!;
  }

  testWidgets('Premier démarrage et génération de sept catégories', (
    tester,
  ) async {
    await startApp(tester);
    expect(find.text('0 produit(s)'), findsOneWidget);
    expect(find.textContaining('Aucun produit'), findsOneWidget);
    expect(find.textContaining('7 catégorie(s)'), findsOneWidget);
    expect(File(p.join(documents.path, 'qsm', 'qsm_local.db')).existsSync(),
        isTrue);
    final rows = await tester.runAsync(() => database!.query('categories'));
    expect(
        rows!.map((row) => row['name']),
        unorderedEquals([
          'Ciment et liants',
          'Fer et acier',
          'Plomberie',
          'Électricité',
          'Outillage',
          'Peinture',
          'Divers',
        ]));
  });

  testWidgets('Saisie avec décimales et recherche par nom, SKU et code-barres',
      (
    tester,
  ) async {
    await startApp(tester);
    await _openProductForm(tester);
    await _fill(tester, 'Référence / SKU *', 'QSM-TUBE-001');
    await _fill(tester, 'Désignation *', 'Tuyau PVC de test');
    await _fill(tester, 'Code-barres (facultatif)', '2000000000101');
    await _tap(tester, find.byType(DropdownButtonFormField<String?>));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Plomberie'));
    await tester.pumpAndSettle();
    await _tap(tester, find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('m'));
    await tester.pumpAndSettle();
    await _fill(tester, 'Prix d’achat', '325,50');
    await _fill(tester, 'Prix de vente', '450,75');
    await _fill(tester, 'Seuil minimum (préparation du module stock)', '4,5');
    await _fill(tester, 'Description / notes', 'Article de démonstration');
    await _tap(tester, find.text('Enregistrer'));
    await _waitFor(tester, _catalogueText('QSM-TUBE-001'));
    await tester.pumpAndSettle();
    expect(find.text('450.75'), findsOneWidget);
    final product = (await products(tester)).single;
    expect(product, containsPair('purchase_price', 325.5));
    expect(product, containsPair('sale_price', 450.75));
    expect(product, containsPair('min_stock', 4.5));
    expect(product, containsPair('unit', 'm'));
    expect(product, containsPair('description', 'Article de démonstration'));

    await _createProduct(
      tester,
      sku: 'QSM-CIMENT-002',
      name: 'Sac de ciment de test',
      afterSave: _catalogueText('QSM-CIMENT-002'),
    );
    expect(find.text('2 produit(s)'), findsOneWidget);
    for (final search in ['Tuyau PVC', 'qsm-tube-001', '2000000000101']) {
      await tester.enterText(find.byType(TextField), search);
      await tester.pump();
      await _waitFor(tester, _catalogueText('QSM-TUBE-001'));
      expect(find.text('1 produit(s)'), findsOneWidget);
      expect(find.text('QSM-CIMENT-002'), findsNothing);
    }
    await tester.enterText(find.byType(TextField), 'aucun résultat');
    await tester.pump();
    await _waitFor(tester, find.textContaining('Aucun produit'));
    expect(find.text('0 produit(s)'), findsOneWidget);
    await _tap(tester, find.byIcon(Icons.clear));
    await _waitFor(tester, _catalogueText('QSM-CIMENT-002'));
    expect(find.text('2 produit(s)'), findsOneWidget);
  });

  testWidgets('Scan Android dans la fiche, le catalogue et la vente',
      (tester) async {
    const code = '000321';
    final previousCamera = MobileScannerPlatform.instance;
    final camera = _TestCamera();
    MobileScannerPlatform.instance = camera;
    addTearDown(() async {
      MobileScannerPlatform.instance = previousCamera;
      await camera.captures.close();
    });
    await startApp(tester);
    tester.view.physicalSize = const Size(360, 820);
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      final repository = ProductRepository();
      for (final (sku, barcode) in [
        ('AUTRE', 'X$code'),
        ('DOUBLON-A', 'DUP'),
        ('DOUBLON-B', 'DUP'),
      ]) {
        await repository.save(
          sku: sku,
          name: sku,
          barcode: barcode,
          unit: 'pièce',
          purchasePrice: 0,
          salePrice: 5,
          minStock: 0,
        );
      }
    });

    final scanButton = find.byType(BarcodeScanButton);
    final dialogScanButton =
        find.descendant(of: find.byType(AlertDialog), matching: scanButton);
    Future<void> openScanner(Finder button) async {
      await _tap(tester, button);
      await tester.pumpAndSettle();
      expect(find.byType(MobileScanner), findsOneWidget);
    }

    await _openProductForm(tester);
    await _fill(tester, 'Référence / SKU *', 'SCAN');
    await _fill(tester, 'Désignation *', 'Article scanné');
    await _fill(tester, 'Prix de vente', '18,50');
    camera.denyPermission = true;
    await openScanner(dialogScanButton);
    expect(find.textContaining('Autorise QSM'), findsOneWidget);
    await _tap(tester, find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('SCAN'), findsOneWidget);

    camera.denyPermission = false;
    await openScanner(dialogScanButton);
    camera.report([code, 'DUP']);
    await tester.pump();
    expect(find.byType(MobileScanner), findsOneWidget);
    camera.report([code]);
    camera.report([code]);
    await tester.pumpAndSettle();
    expect(find.text('Nouveau produit').hitTestable(), findsOneWidget);
    await _tap(tester, find.text('Enregistrer'));
    await _waitFor(tester, _catalogueText('SCAN').hitTestable());
    await tester.pumpAndSettle();
    expect((await products(tester)).last['barcode'], code);

    await openScanner(scanButton);
    camera.report([code]);
    await _waitFor(tester, find.text('1 produit(s)').hitTestable());
    expect(_catalogueText('SCAN'), findsOneWidget);
    expect(_catalogueText('AUTRE'), findsNothing);

    await _tap(tester, find.text('Ventes'));
    await _waitFor(tester, find.text('Nouvelle vente'));
    await _tap(tester, find.text('Nouvelle vente'));
    await tester.pumpAndSettle();
    await _fill(tester, 'Numéro du document', 'SCAN-VTE');
    await openScanner(dialogScanButton);
    camera.report([code]);
    await tester.pumpAndSettle();
    expect(find.text('SCAN · Article scanné'), findsWidgets);
    expect(
      tester
          .widget<TextFormField>(
              find.widgetWithText(TextFormField, 'Prix unitaire'))
          .initialValue,
      '18.5',
    );
    for (final (detected, message) in [
      ('INCONNU', 'Aucun produit actif'),
      ('DUP', 'Plusieurs produits'),
    ]) {
      await openScanner(dialogScanButton);
      camera.report([detected]);
      await tester.pumpAndSettle();
      expect(find.textContaining(message), findsOneWidget);
    }
    await _tap(tester, find.text('Enregistrer'));
    await _waitFor(tester, find.text('SCAN-VTE').hitTestable());
    final lines = await tester.runAsync(() => database!.rawQuery('''
      SELECT p.sku, l.unit_price FROM sales_document_lines l
      JOIN products p ON p.id = l.product_id
    '''));
    expect(lines, [containsPair('sku', 'SCAN')]);
    expect(lines!.single['unit_price'], 18.5);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('Refus des champs obligatoires vides et des prix invalides', (
    tester,
  ) async {
    await startApp(tester);
    await _openProductForm(tester);
    await _tap(tester, find.text('Enregistrer'));
    expect(find.text('Champ obligatoire'), findsNWidgets(2));
    await _fill(tester, 'Référence / SKU *', 'QSM-INVALIDE-001');
    await _fill(tester, 'Désignation *', 'Produit invalide');
    await _fill(tester, 'Prix d’achat', '-1');
    await _fill(tester, 'Prix de vente', 'abc');
    await _tap(tester, find.text('Enregistrer'));
    expect(find.text('Nombre invalide'), findsNWidgets(2));
    expect(await products(tester), isEmpty);
  });

  testWidgets('Refus d’un doublon de référence SKU avec une autre casse', (
    tester,
  ) async {
    await startApp(tester);
    await _createProduct(
      tester,
      sku: 'QSM-VIS-001',
      name: 'Boîte de vis',
      afterSave: _catalogueText('QSM-VIS-001'),
    );
    await _createProduct(
      tester,
      sku: 'qsm-vis-001',
      name: 'Doublon de vis',
      afterSave: find.textContaining('Enregistrement impossible'),
    );
    expect(find.byType(AlertDialog), findsOneWidget);
    final rows = await products(tester);
    expect(rows.single['name'], 'Boîte de vis');
  });

  testWidgets('Modification persistante et archivage sans suppression', (
    tester,
  ) async {
    await startApp(tester);
    await _createProduct(
      tester,
      sku: 'QSM-CLE-001',
      name: 'Clé plate',
      afterSave: _catalogueText('QSM-CLE-001'),
    );
    final original = (await products(tester)).single;
    await _tap(tester, find.byTooltip('Modifier'));
    await tester.pumpAndSettle();
    await _fill(tester, 'Désignation *', 'Clé plate 13 mm');
    await _fill(tester, 'Prix de vente', '875,25');
    await _tap(tester, find.text('Enregistrer'));
    await _waitFor(tester, _catalogueText('Clé plate 13 mm'));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() => database!.close());
    await startApp(tester);
    expect(find.text('Clé plate 13 mm'), findsOneWidget);
    expect(find.text('875.25'), findsOneWidget);
    expect((await products(tester)).single['id'], original['id']);

    await _tap(tester, find.byTooltip('Archiver'));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Annuler'));
    await tester.pumpAndSettle();
    expect(find.text('QSM-CLE-001'), findsOneWidget);
    await _tap(tester, find.byTooltip('Archiver'));
    await tester.pumpAndSettle();
    await _tap(tester, find.widgetWithText(FilledButton, 'Archiver'));
    await _waitFor(tester, find.text('0 produit(s)'));
    expect(find.text('QSM-CLE-001'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() => database!.close());
    await startApp(tester);
    expect(find.text('0 produit(s)'), findsOneWidget);
    final archived = (await products(tester)).single;
    expect(archived['id'], original['id']);
    expect(archived['name'], 'Clé plate 13 mm');
    expect(archived['sale_price'], 875.25);
    expect(archived['active'], 0);
  });

  testWidgets('Refus d’un prix infini', (tester) async {
    await startApp(tester);
    await _openProductForm(tester);
    await _fill(tester, 'Référence / SKU *', 'QSM-INFINI-001');
    await _fill(tester, 'Désignation *', 'Produit avec prix infini');
    await _fill(tester, 'Prix de vente', 'Infinity');
    await _tap(tester, find.text('Enregistrer'));
    final invalid = find.text('Nombre invalide');
    await _waitFor(
      tester,
      find.byWidgetPredicate(
        (widget) =>
            widget is Text &&
            (widget.data == 'Nombre invalide' || widget.data == 'Infinity'),
      ),
    );
    final rows = await products(tester);
    expect(
      rows,
      isEmpty,
      reason: 'Un prix infini ne doit pas être enregistré dans SQLite.',
    );
    expect(invalid, findsOneWidget);
  });

  testWidgets('Ajout et disponibilité d’une catégorie dans le formulaire', (
    tester,
  ) async {
    await startApp(tester);
    await _tap(tester, find.byTooltip('Ajouter une catégorie'));
    await tester.pumpAndSettle();
    final field = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(field, 'Fixations de test');
    await _tap(tester, find.text('Ajouter'));
    expect(tester.takeException(), isNull);
    await _waitFor(tester, find.textContaining('8 catégorie(s)'));
    await tester.pumpAndSettle();
    final rows = await tester.runAsync(
      () => database!.query(
        'categories',
        where: 'name = ?',
        whereArgs: ['Fixations de test'],
      ),
    );
    expect(rows, hasLength(1));
    await _openProductForm(tester);
    await _tap(tester, find.byType(DropdownButtonFormField<String?>));
    await tester.pumpAndSettle();
    expect(find.text('Fixations de test'), findsOneWidget);
    await _tap(tester, find.text('Fixations de test'));
    await tester.pumpAndSettle();
  });
}
