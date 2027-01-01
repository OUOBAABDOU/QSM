import 'package:sqflite/sqflite.dart';

Future<void> migrateConsignmentV38(DatabaseExecutor db) async {
  await db.execute('''
    ALTER TABLE products ADD COLUMN consignment_minor INTEGER NOT NULL DEFAULT 0
    CHECK(consignment_minor >= 0)
  ''');
  await db.execute('''
    ALTER TABLE product_unit_conversions ADD COLUMN consignment_minor INTEGER NOT NULL DEFAULT 0
    CHECK(consignment_minor >= 0)
  ''');
  await db.execute('''
    ALTER TABLE sales_documents ADD COLUMN consignment_total REAL NOT NULL DEFAULT 0
    CHECK(consignment_total >= 0)
  ''');
  await db.execute('''
    CREATE TABLE sale_consignment_lines (
      id TEXT PRIMARY KEY,
      sale_line_id TEXT NOT NULL UNIQUE,
      unit_name TEXT NOT NULL,
      units_sold REAL NOT NULL CHECK(units_sold > 0),
      amount_minor INTEGER NOT NULL CHECK(amount_minor >= 0),
      units_returned REAL NOT NULL DEFAULT 0 CHECK(units_returned >= 0),
      FOREIGN KEY(sale_line_id) REFERENCES sales_document_lines(id) ON DELETE CASCADE
    )
  ''');
}
