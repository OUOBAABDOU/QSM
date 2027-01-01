import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:qsm/data/app_database.dart';
import 'package:qsm/data/activity_configuration_repository.dart';
import 'package:qsm/data/commercial_document_repository.dart';
import 'package:qsm/data/daily_summary_repository.dart';
import 'package:qsm/data/experience_repository.dart';
import 'package:qsm/data/expense_repository.dart';
import 'package:qsm/data/cash_repository.dart';
import 'package:qsm/data/pos_repository.dart';
import 'package:qsm/data/product_repository.dart';
import 'package:qsm/data/sales_repository.dart';
import 'package:qsm/data/security_repository.dart';
import 'package:qsm/data/stock_repository.dart';
import 'package:qsm/models/sale_line_input.dart';
import 'package:qsm/models/commercial_document.dart';
import 'package:sqflite/sqflite.dart';

class _Documents extends PathProviderPlatform {
  _Documents(this.directory);
  final Directory directory;
  @override
  Future<String?> getApplicationDocumentsPath() async => directory.path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late PathProviderPlatform original;
  late Database db;
  late SecurityRepository security;
  late QsmSession owner;
  const password = 'Phrase de test USMS';

  setUp(() async {
    directory = Directory.systemTemp.createTempSync('usms-test-');
    original = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Documents(directory);
    await AppDatabase.instance.initialize();
    db = AppDatabase.instance.db;
    security = SecurityRepository(db);
    await security.createOwner(
        username: 'owner', displayName: 'Propriétaire', password: password);
    owner = (await security.login('owner', password, platform: 'test'))!;
  });

  tearDown(() async {
    if (db.isOpen) await db.close();
    await databaseFactory
        .deleteDatabase(path.join(directory.path, 'qsm', 'qsm_local.db'));
    PathProviderPlatform.instance = original;
    directory.deleteSync(recursive: true);
  });

  test('Initialisation et changement de mode conservent les données communes',
      () async {
    final experience = ExperienceRepository(owner);
    expect(await experience.mode(), InterfaceMode.simplified);
    await experience.initialize(
      businessName: 'Boutique test',
      currency: 'XOF',
      profile: const InstallationProfile(activity: ActivityProfile.retail),
    );
    expect(await experience.mode(), InterfaceMode.simplified);
    expect((await experience.profile()).activity, ActivityProfile.retail);
    expect(
        await db
            .query('categories', where: 'name = ?', whereArgs: ['Épicerie']),
        hasLength(1));
    await ProductRepository().save(
        sku: 'TEST',
        name: 'Article',
        unit: 'pièce',
        purchasePrice: 50,
        salePrice: 100,
        minStock: 0);
    final before = (await ProductRepository().list()).single.id;
    await expectLater(
        experience.saveMode(InterfaceMode.advanced), throwsStateError);
    await experience.saveProfile(const InstallationProfile(
        activity: ActivityProfile.retail, advancedAccess: true));
    expect(await experience.mode(), InterfaceMode.simplified);
    await experience.saveMode(InterfaceMode.advanced);
    expect(await experience.mode(), InterfaceMode.advanced);
    expect((await ProductRepository().list()).single.id, before);
    await experience.saveMode(InterfaceMode.simplified);
    expect((await ProductRepository().list()).single.id, before);
    await expectLater(
        experience.initialize(
          businessName: 'Autre',
          currency: 'XOF',
          profile: const InstallationProfile(),
        ),
        throwsStateError);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('Un employé change son affichage sans modifier la configuration',
      () async {
    await security.createEmployee(owner,
        username: 'caissier',
        displayName: 'Caissier',
        password: password,
        role: 'CASHIER');
    final cashier =
        (await security.login('caissier', password, platform: 'test'))!;
    final experience = ExperienceRepository(cashier);
    await ExperienceRepository(owner)
        .saveProfile(const InstallationProfile(advancedAccess: true));
    await ExperienceRepository(owner).saveMode(InterfaceMode.advanced);
    await expectLater(
        experience.saveMode(InterfaceMode.advanced), throwsStateError);
    await experience.saveMode(InterfaceMode.simplified);
    expect(await experience.mode(), InterfaceMode.simplified);
    expect(await ExperienceRepository(owner).mode(), InterfaceMode.advanced);
    await expectLater(
        experience.saveProfile(const InstallationProfile()), throwsStateError);
    await security.logout(cashier);
    await expectLater(
        experience.saveMode(InterfaceMode.advanced), throwsStateError);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('Les anciennes préférences avancées restent masquées par défaut',
      () async {
    final experience = ExperienceRepository(owner);
    await db.insert('qsm_settings', {
      'key': 'commerce_beta_interface_mode_${owner.userId}',
      'value': 'advanced',
    });
    expect(await experience.mode(), InterfaceMode.simplified);
    expect(const InstallationProfile().enabledModules, isEmpty);
    await experience
        .saveProfile(const InstallationProfile(advancedAccess: true));
    expect(await experience.mode(), InterfaceMode.simplified);
    await experience.saveMode(InterfaceMode.advanced);
    await experience.saveProfile(const InstallationProfile());
    expect(await experience.mode(), InterfaceMode.simplified);
    await experience
        .saveProfile(const InstallationProfile(advancedAccess: true));
    expect(await experience.mode(), InterfaceMode.simplified);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test(
      'La configuration libre est versionnée et ses champs produits persistent',
      () async {
    final experience = ExperienceRepository(owner);
    await experience.initialize(
      businessName: 'Commerce test',
      currency: 'XOF',
      profile: const InstallationProfile(activity: ActivityProfile.hardware),
    );
    final configuration = ActivityConfigurationRepository(owner);
    final initial = await configuration.load();
    final category = ConfigCategory(newConfigurationId(), 'Nouvelle peinture');
    final customUnit = ConfigUnit('new:${newConfigurationId()}', 'Bidon 5 L');
    final field = ProductField(newConfigurationId(), 'Diamètre', 'number');
    final changed = ActivityConfiguration(
      version: initial.version,
      activity: initial.activity,
      categories: [...initial.categories, category],
      units: [...initial.units, customUnit],
      fields: [field],
    );
    await configuration.save(changed);
    final saved = await configuration.load();
    expect(saved.categories.any((item) => item.name == 'Nouvelle peinture'),
        isTrue);
    expect(saved.units.any((item) => item.name == 'Bidon 5 L'), isTrue);
    expect(saved.fields.single.name, 'Diamètre');

    await ProductRepository().save(
      sku: 'CUSTOM-1',
      name: 'Tube test',
      categoryId: category.id,
      unit: 'm',
      purchasePrice: 2,
      salePrice: 4,
      minStock: 0,
      customFields: {field.id: '12.5'},
    );
    final product = (await ProductRepository().list()).single;
    expect((await ProductRepository().customFieldValues(product.id))[field.id],
        '12.5');

    await expectLater(configuration.save(initial), throwsStateError,
        reason:
            'Une configuration ancienne ne doit pas écraser la version validée.');
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('Le profil maquis propose les catégories et unités du maquis',
      () async {
    final experience = ExperienceRepository(owner);
    await experience.initialize(
      businessName: 'Maquis test',
      currency: 'XOF',
      profile: const InstallationProfile(activity: ActivityProfile.maquis),
    );

    expect((await experience.profile()).activity, ActivityProfile.maquis);
    expect(activityLabel(ActivityProfile.maquis), 'Maquis – boissons et restauration');
    expect(
        suggestedCategories(ActivityProfile.maquis),
        containsAll([
          'Plats préparés',
          'Grillades',
          'Accompagnements',
          'Petite restauration',
          'Boissons gazeuses',
          'Eaux',
          'Jus et boissons énergisantes',
          'Bières',
          'Vins',
          'Spiritueux',
        ]));
    expect(
        suggestedUnits(ActivityProfile.maquis),
        containsAll([
          'portion',
          'assiette',
          'brochette',
          'plat',
          'bouteille',
          'canette',
          'casier',
          'carton',
          'verre',
          'litre',
        ]));
    final categories = await db.query('categories', columns: ['name']);
    expect(categories.map((row) => row['name']), contains('Bières'));
  });

  test('La photo d’un produit est conservée puis peut être retirée', () async {
    final repository = ProductRepository();
    final image = Uint8List.fromList([1, 2, 3, 4]);
    await repository.save(
      sku: 'BOISSON-1',
      name: 'Boisson test',
      unit: 'bouteille',
      purchasePrice: 300,
      salePrice: 500,
      minStock: 2,
      imageBytes: image,
    );
    var product = (await repository.list()).single;
    expect(product.imageBytes?.toList(), image.toList());

    await repository.save(
      id: product.id,
      sku: product.sku,
      barcode: product.barcode,
      name: product.name,
      unit: product.unit,
      purchasePrice: product.purchasePrice,
      salePrice: product.salePrice,
      minStock: product.minStock,
      removeImage: true,
    );
    product = (await repository.list()).single;
    expect(product.imageBytes, isNull);
  });

  test('La devise est protégée après le premier mouvement de stock', () async {
    final experience = ExperienceRepository(owner);
    await experience.initialize(
      businessName: 'Commerce test',
      currency: 'XOF',
      profile: const InstallationProfile(),
    );
    final documents = CommercialDocumentRepository(owner);
    await documents.saveSettings(
        const BusinessIdentity(name: 'Commerce test', currency: 'GHS'));
    await ProductRepository().save(
      sku: 'CURRENCY-1',
      name: 'Article test',
      unit: 'pièce',
      purchasePrice: 1,
      salePrice: 2,
      minStock: 0,
    );
    final product = (await ProductRepository().list()).single;
    await StockRepository().receive(
        productId: product.id, locationId: 'location_store_main', quantity: 1);
    await expectLater(
        documents.saveSettings(
            const BusinessIdentity(name: 'Commerce test', currency: 'XOF')),
        throwsStateError);
    expect((await documents.settings()).currency, 'GHS');
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('Le résumé distingue une vente à crédit de l’argent reçu', () async {
    await ProductRepository().save(
        sku: 'TEST',
        name: 'Article',
        unit: 'pièce',
        purchasePrice: 50,
        salePrice: 100,
        minStock: 0);
    final product = (await ProductRepository().list()).single.id;
    const location = 'location_store_main';
    await StockRepository()
        .receive(productId: product, locationId: location, quantity: 5);
    final sales = SalesRepository(db);
    final customer =
        await sales.createCustomer(code: 'C1', name: 'Client', actor: owner);
    final cash = CashRepository(db);
    final register = (await cash.registers()).single['id'] as String;
    final session = await cash.openSession(
        cashRegisterId: register, openingAmountMinor: 10000);
    final sale = await sales.createDocument(
        number: 'CREDIT-1',
        type: 'SALE',
        customerId: customer,
        locationId: location,
        channel: 'RETAIL',
        paymentMode: 'CREDIT',
        lines: [
          SaleLineInput(productId: product, quantity: 2, unitPrice: 100)
        ]);
    await PosRepository(owner).finalize(sale, session, const [], 'credit-test');
    final summary = await DailySummaryRepository(owner).load();
    expect(summary.saleCount, 1);
    expect(summary.salesMinor, 20000);
    expect(summary.receivedMinor, 0);
    expect(summary.expensesMinor, 0);
    expect(summary.cashBalanceMinor, 10000);
    expect(summary.stockAlertCount, isNotNull);
    expect(summary.estimatedMarginMinor, 10000);
    await db.update('products', {'purchase_price': 80},
        where: 'id = ?', whereArgs: [product]);
    expect((await DailySummaryRepository(owner).load()).estimatedMarginMinor,
        10000);
    await db.update('sales_document_lines', {'unit_cost_at_sale': null},
        where: 'document_id = ?', whereArgs: [sale]);
    final incomplete = await DailySummaryRepository(owner).load();
    expect(incomplete.estimatedMarginMinor, isNull);
    expect(incomplete.missingCostLines, 1);
    final expenses = ExpenseRepository(owner);
    final personal = await expenses.submit(
        session, 1000, 'Prélèvement', 'Personnel', 'personal-1',
        personal: true);
    await expenses.decide(personal, approve: true);
    await expenses.pay(personal, 'pay-personal-1');
    final after = await DailySummaryRepository(owner).load();
    expect(after.expensesMinor, 0);
    expect(after.personalExpensesMinor, 1000);
    expect(after.cashBalanceMinor, 9000);
  }, timeout: const Timeout(Duration(minutes: 2)));
}
