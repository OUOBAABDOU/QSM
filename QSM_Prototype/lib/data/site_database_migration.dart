import 'package:sqflite/sqflite.dart';

class SiteDatabaseMigration {
  static Future<void> migrateV6ToV7(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE construction_sites (
        id TEXT PRIMARY KEY,
        site_code TEXT NOT NULL COLLATE NOCASE UNIQUE,
        name TEXT NOT NULL,
        customer_id TEXT,
        address TEXT,
        manager_name TEXT,
        manager_phone TEXT,
        start_date TEXT,
        expected_end_date TEXT,
        actual_end_date TEXT,
        status TEXT NOT NULL DEFAULT 'ACTIVE'
          CHECK(status IN ('ACTIVE','ON_HOLD','COMPLETED','CANCELLED')),
        notes TEXT,
        created_by TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        FOREIGN KEY(customer_id) REFERENCES customers(id)
      )
    ''');
    await db
        .execute('CREATE INDEX idx_sites_status ON construction_sites(status)');
    await db.execute(
        'CREATE INDEX idx_sites_customer ON construction_sites(customer_id)');

    await db.execute('''
      CREATE TABLE site_material_transactions (
        id TEXT PRIMARY KEY,
        site_id TEXT NOT NULL,
        product_id TEXT NOT NULL,
        transaction_type TEXT NOT NULL
          CHECK(transaction_type IN ('DISPATCH','RETURN','CONSUMPTION','ADJUSTMENT_IN','ADJUSTMENT_OUT')),
        quantity REAL NOT NULL CHECK(quantity > 0),
        stock_location_id TEXT,
        stock_movement_id TEXT,
        unit_cost REAL NOT NULL DEFAULT 0 CHECK(unit_cost >= 0),
        lot_number TEXT,
        serial_number TEXT,
        reference TEXT,
        note TEXT,
        created_by TEXT,
        created_at TEXT NOT NULL,
        FOREIGN KEY(site_id) REFERENCES construction_sites(id),
        FOREIGN KEY(product_id) REFERENCES products(id),
        FOREIGN KEY(stock_location_id) REFERENCES stock_locations(id),
        FOREIGN KEY(stock_movement_id) REFERENCES stock_movements(id)
      )
    ''');
    await db.execute(
        'CREATE INDEX idx_site_tx_site_product ON site_material_transactions(site_id, product_id, created_at)');
    await db.execute(
        'CREATE INDEX idx_site_tx_stock_movement ON site_material_transactions(stock_movement_id)');
  }
}
