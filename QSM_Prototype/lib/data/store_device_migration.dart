import 'package:sqflite/sqflite.dart';

Future<void> migrateStoreDevices(DatabaseExecutor db) async {
  for (final table in ['products', 'stock_locations']) {
    await db.execute('ALTER TABLE $table ADD COLUMN server_id TEXT');
    await db
        .execute('CREATE UNIQUE INDEX ${table}_server_id ON $table(server_id)');
  }
  await db.execute('''
    CREATE TABLE qsm_store_devices (
      device_id TEXT PRIMARY KEY,
      name TEXT NOT NULL,
      store_id TEXT NOT NULL,
      store_name TEXT NOT NULL,
      login TEXT NOT NULL,
      role TEXT NOT NULL,
      paired_at TEXT NOT NULL,
      address TEXT NOT NULL,
      verified_at TEXT NOT NULL
    )
  ''');
  await db.execute('''
    CREATE TABLE qsm_starting_stock (
      singleton INTEGER PRIMARY KEY CHECK(singleton = 1),
      store_id TEXT NOT NULL,
      captured_at TEXT NOT NULL
    )
  ''');
  await db.execute('''
    CREATE TABLE qsm_shared_product_codes (
      code TEXT PRIMARY KEY,
      product_id TEXT NOT NULL REFERENCES products(id),
      unit TEXT NOT NULL,
      stock_factor REAL NOT NULL CHECK(stock_factor > 0)
    )
  ''');
  await db.execute('''
    CREATE INDEX qsm_shared_codes_product ON qsm_shared_product_codes(product_id)
  ''');
}
