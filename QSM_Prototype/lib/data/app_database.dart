import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../imports/import_model.dart';
import 'cash_database_migration.dart';
import 'category_sku_prefix_migration.dart';
import 'contacts_migration.dart';
import 'delivery_database_migration.dart';
import 'local_backup_repository.dart';
import 'local_documents_migration.dart';
import 'mobile_store_migration.dart';
import 'operations_migrations.dart';
import 'product_units_migration.dart';
import 'product_image_migration.dart';
import 'activity_configuration_migration.dart';
import 'purchase_database_migration.dart';
import 'sales_database_migration.dart';
import 'security_migration.dart';
import 'service_table_migration.dart';
import 'consignment_migration.dart';
import 'consignment_credit_migration.dart';
import 'consignment_sync_migration.dart';
import 'shared_credit_migration.dart';
import 'shared_purchases_migration.dart';
import 'site_database_migration.dart';
import 'store_device_migration.dart';
import 'store_offline_migration.dart';
import 'store_sync_migration.dart';
import 'supplier_billing_migration.dart';
import 'usage_policy_migration.dart';

class AppDatabase {
  AppDatabase._();
  static final AppDatabase instance = AppDatabase._();
  static const schemaVersion = 42;
  Database? _db;

  bool get isOpen => _db?.isOpen ?? false;

  Future<void> restore(PreparedLocalBackup backup) async {
    final current = db;
    final path = current.path;
    await current.close();
    _db = null;
    try {
      await backup.restoreInto(path);
    } finally {
      await initialize();
    }
  }

  Future<void> initialize({int version = schemaVersion}) async {
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }
    final dir = await getApplicationDocumentsDirectory();
    const demoRun = String.fromEnvironment('QSM_DEMO_RUN');
    if (demoRun.isNotEmpty && !RegExp(r'^\d{8}_\d{2}$').hasMatch(demoRun)) {
      throw ArgumentError('Identifiant de démonstration invalide.');
    }
    final folder = demoRun.isEmpty ? 'qsm' : 'qsm_demo_$demoRun';
    final dbPath = p.join(dir.path, folder, 'qsm_local.db');
    await Directory(p.dirname(dbPath)).create(recursive: true);
    _db = await openDatabase(
      dbPath,
      version: version,
      onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE categories (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL COLLATE NOCASE UNIQUE,
            created_at TEXT NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE products (
            id TEXT PRIMARY KEY,
            sku TEXT NOT NULL COLLATE NOCASE UNIQUE,
            barcode TEXT,
            name TEXT NOT NULL,
            category_id TEXT,
            unit TEXT NOT NULL,
            purchase_price REAL NOT NULL DEFAULT 0,
            sale_price REAL NOT NULL DEFAULT 0,
            min_stock REAL NOT NULL DEFAULT 0,
            description TEXT,
            active INTEGER NOT NULL DEFAULT 1,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            FOREIGN KEY(category_id) REFERENCES categories(id)
          )
        ''');
        await db.execute('CREATE INDEX idx_products_name ON products(name)');
        await db.execute('CREATE INDEX idx_products_sku ON products(sku)');
        final now = DateTime.now().toIso8601String();
        for (final name in [
          'Ciment et liants',
          'Fer et acier',
          'Plomberie',
          'Électricité',
          'Outillage',
          'Peinture',
          'Divers'
        ]) {
          await db.insert('categories', {
            'id': 'seed_${name.hashCode}',
            'name': name,
            'created_at': now,
          });
        }
        await _upgrade(db, 1, version);
      },
      onUpgrade: _upgrade,
    );
  }

  static Future<void> _upgrade(
    DatabaseExecutor db,
    int oldVersion,
    int newVersion,
  ) async {
    if (oldVersion < 2 && newVersion >= 2) {
      await _createStockTables(db);
    }
    if (oldVersion < 3 && newVersion >= 3) {
      await PurchaseDatabaseMigration.migrateV2ToV3(db);
    }
    if (oldVersion < 4 && newVersion >= 4) {
      await SalesDatabaseMigration.migrateV3ToV4(db);
    }
    if (oldVersion < 5 && newVersion >= 5) {
      await migrateCashV4ToV5(db);
    }
    if (oldVersion < 6 && newVersion >= 6) {
      await DeliveryDatabaseMigration.migrateV5ToV6(db);
    }
    if (oldVersion < 7 && newVersion >= 7) {
      await SiteDatabaseMigration.migrateV6ToV7(db);
    }
    if (oldVersion < 8 && newVersion >= 8) {
      await migrateSupplierBillingV7ToV8(db);
    }
    if (oldVersion < 9 && newVersion >= 9) await migrateStockTraceability(db);
    if (oldVersion < 10 && newVersion >= 10) {
      await SecurityMigration.up(db);
      await migrateOperationKeys(db);
    }
    if (oldVersion < 11 && newVersion >= 11) {
      await ContactsMigration.up(db);
      await linkExistingContacts(db);
    }
    if (oldVersion < 13 && newVersion >= 13) await migrateSupplierReturns(db);
    if (oldVersion < 14 && newVersion >= 14) await migratePos(db);
    if (oldVersion < 15 && newVersion >= 15) await migrateExpenses(db);
    if (oldVersion < 16 && newVersion >= 16) await migrateInventory(db);
    if (oldVersion < 17 && newVersion >= 17) await migrateLocalDocuments(db);
    if (oldVersion < 18 && newVersion >= 18) {
      await db.insert('qsm_permissions', {
        'code': manageImportsPermission,
        'label': 'Importer des données Excel et CSV',
      });
      for (final role in ['OWNER', 'MANAGER']) {
        await db.insert('qsm_role_permissions', {
          'role_id': role,
          'permission_code': manageImportsPermission,
        });
      }
    }
    if (oldVersion < 19 && newVersion >= 19) await migrateProductUnits(db);
    if (oldVersion < 20 && newVersion >= 20) {
      await db.execute('''
        ALTER TABLE products ADD COLUMN wholesale_price REAL
        CHECK(wholesale_price >= 0)
      ''');
      await db.execute('''
        ALTER TABLE products ADD COLUMN professional_price REAL
        CHECK(professional_price >= 0)
      ''');
      await db.execute('''
        ALTER TABLE sales_documents ADD COLUMN pricing_tier TEXT
        CHECK(pricing_tier IN ('RETAIL', 'WHOLESALE', 'PROFESSIONAL'))
      ''');
    }
    if (oldVersion < 21 && newVersion >= 21) {
      await SalesDatabaseMigration.migrateV20ToV21(db);
    }
    if (oldVersion < 22 && newVersion >= 22) {
      await migrateStoreDevices(db);
    }
    if (oldVersion < 23 && newVersion >= 23) {
      await migrateStoreSync(db);
    }
    if (oldVersion < 24 && newVersion >= 24) {
      await migrateStoreOffline(db);
    }
    if (oldVersion < 25 && newVersion >= 25) {
      await migrateMobileStore(db);
    }
    if (oldVersion < 26 && newVersion >= 26) {
      await migrateSharedPurchases(db);
    }
    if (oldVersion < 27 && newVersion >= 27) {
      await migrateSharedCredit(db);
    }
    if (oldVersion < 28 && newVersion >= 28) {
      await migrateStoreTransfers(db);
    }
    if (oldVersion < 29 && newVersion >= 29) {
      await migrateStoreAdjustments(db);
    }
    if (oldVersion < 30 && newVersion >= 30) {
      await migrateStoreDeliveries(db);
    }
    if (oldVersion < 31 && newVersion >= 31) {
      await migrateMobileJoinRequests(db);
    }
    if (oldVersion < 32 && newVersion >= 32) {
      await db.execute('''
        ALTER TABLE sales_document_lines ADD COLUMN unit_cost_at_sale REAL
        CHECK(unit_cost_at_sale IS NULL OR unit_cost_at_sale > 0)
      ''');
      await db.execute('''
        ALTER TABLE cash_expenses ADD COLUMN expense_kind TEXT NOT NULL
        DEFAULT 'business' CHECK(expense_kind IN ('business', 'personal'))
      ''');
    }
    if (oldVersion < 33 && newVersion >= 33) {
      await migrateActivityConfiguration(db);
    }
    if (oldVersion < 34 && newVersion >= 34) {
      await migrateToV34(db);
    }
    if (oldVersion < 35 && newVersion >= 35) {
      await migrateUsagePolicyV35(db);
    }
    if (oldVersion < 36 && newVersion >= 36) {
      await migrateProductImageV36(db);
    }
    if (oldVersion < 37 && newVersion >= 37) {
      await migrateServiceTablesV37(db);
    }
    if (oldVersion < 38 && newVersion >= 38) {
      await migrateConsignmentV38(db);
    }
    if (oldVersion < 39 && newVersion >= 39) {
      await migrateConsignmentCreditV39(db);
    }
    if (oldVersion < 40 && newVersion >= 40) {
      await migrateConsignmentSyncV40(db);
    }
    if (oldVersion < 41 && newVersion >= 41) {
      await migrateConsignmentSyncV41(db);
    }
    if (oldVersion < 42 && newVersion >= 42) {
      await migrateConsignmentSyncV42(db);
    }
  }

  static Future<void> _createStockTables(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE stock_locations (
        id TEXT PRIMARY KEY, code TEXT NOT NULL UNIQUE, name TEXT NOT NULL,
        location_type TEXT NOT NULL CHECK(location_type IN ('STORE','WAREHOUSE')),
        active INTEGER NOT NULL DEFAULT 1, created_at TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE stock_movements (
        id TEXT PRIMARY KEY, product_id TEXT NOT NULL, movement_type TEXT NOT NULL
          CHECK(movement_type IN ('OPENING','RECEIPT','ISSUE','TRANSFER_IN','TRANSFER_OUT','ADJUSTMENT_IN','ADJUSTMENT_OUT')),
        quantity REAL NOT NULL CHECK(quantity > 0), from_location_id TEXT,
        to_location_id TEXT, reference TEXT, note TEXT, created_at TEXT NOT NULL,
        FOREIGN KEY(product_id) REFERENCES products(id),
        FOREIGN KEY(from_location_id) REFERENCES stock_locations(id),
        FOREIGN KEY(to_location_id) REFERENCES stock_locations(id),
        CHECK(from_location_id IS NOT NULL OR to_location_id IS NOT NULL)
      )
    ''');
    await db.execute(
        'CREATE INDEX idx_stock_movements_product ON stock_movements(product_id, created_at)');
    await db.execute(
        'CREATE INDEX idx_stock_movements_locations ON stock_movements(from_location_id, to_location_id)');
    final now = DateTime.now().toIso8601String();
    await db.insert('stock_locations', {
      'id': 'location_store_main',
      'code': 'MAG-01',
      'name': 'Magasin principal',
      'location_type': 'STORE',
      'created_at': now,
    });
    await db.insert('stock_locations', {
      'id': 'location_warehouse_main',
      'code': 'DEP-01',
      'name': 'Dépôt principal',
      'location_type': 'WAREHOUSE',
      'created_at': now,
    });
  }

  Database get db {
    final value = _db;
    if (value == null) throw StateError('Base de données non initialisée');
    return value;
  }
}
