import 'package:sqflite/sqflite.dart';

Future<void> migrateProductUnits(DatabaseExecutor db) async {
  await db.execute('''
    CREATE TABLE product_unit_conversions (
      id TEXT PRIMARY KEY,
      product_id TEXT NOT NULL REFERENCES products(id),
      name TEXT NOT NULL COLLATE NOCASE,
      stock_factor REAL NOT NULL CHECK(stock_factor > 0),
      UNIQUE(product_id, name)
    )
  ''');
  for (final table in ['purchase_order_lines', 'sales_document_lines']) {
    await db.execute('ALTER TABLE $table ADD COLUMN entered_unit TEXT');
    await db.execute('ALTER TABLE $table ADD COLUMN entered_quantity REAL');
    await db.execute('ALTER TABLE $table ADD COLUMN entered_unit_price REAL');
    await db.execute(
        'ALTER TABLE $table ADD COLUMN stock_factor REAL NOT NULL DEFAULT 1 CHECK(stock_factor > 0)');
  }
}
