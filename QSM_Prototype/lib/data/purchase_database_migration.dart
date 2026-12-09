import 'package:sqflite/sqflite.dart';

/// Migration additive de la base QSM v2 vers v3.
class PurchaseDatabaseMigration {
  static Future<void> migrateV2ToV3(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE suppliers (
        id TEXT PRIMARY KEY,
        code TEXT NOT NULL COLLATE NOCASE UNIQUE,
        name TEXT NOT NULL,
        phone TEXT,
        email TEXT,
        address TEXT,
        contact_person TEXT,
        tax_number TEXT,
        notes TEXT,
        active INTEGER NOT NULL DEFAULT 1,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');
    await db.execute('CREATE INDEX idx_suppliers_name ON suppliers(name)');

    await db.execute('''
      CREATE TABLE purchase_orders (
        id TEXT PRIMARY KEY,
        order_number TEXT NOT NULL COLLATE NOCASE UNIQUE,
        supplier_id TEXT NOT NULL,
        order_date TEXT NOT NULL,
        expected_date TEXT,
        status TEXT NOT NULL DEFAULT 'DRAFT'
          CHECK(status IN ('DRAFT','ORDERED','PARTIALLY_RECEIVED','RECEIVED','CANCELLED')),
        notes TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        FOREIGN KEY(supplier_id) REFERENCES suppliers(id)
      )
    ''');
    await db.execute(
        'CREATE INDEX idx_purchase_orders_supplier ON purchase_orders(supplier_id, order_date)');
    await db.execute(
        'CREATE INDEX idx_purchase_orders_status ON purchase_orders(status)');

    await db.execute('''
      CREATE TABLE purchase_order_lines (
        id TEXT PRIMARY KEY,
        purchase_order_id TEXT NOT NULL,
        product_id TEXT NOT NULL,
        quantity_ordered REAL NOT NULL CHECK(quantity_ordered > 0),
        quantity_received REAL NOT NULL DEFAULT 0 CHECK(quantity_received >= 0),
        unit_cost REAL NOT NULL DEFAULT 0 CHECK(unit_cost >= 0),
        FOREIGN KEY(purchase_order_id) REFERENCES purchase_orders(id) ON DELETE CASCADE,
        FOREIGN KEY(product_id) REFERENCES products(id),
        UNIQUE(purchase_order_id, product_id)
      )
    ''');

    await db.execute('''
      CREATE TABLE purchase_receipts (
        id TEXT PRIMARY KEY,
        receipt_number TEXT NOT NULL COLLATE NOCASE UNIQUE,
        purchase_order_id TEXT NOT NULL,
        location_id TEXT NOT NULL,
        received_at TEXT NOT NULL,
        note TEXT,
        created_at TEXT NOT NULL,
        FOREIGN KEY(purchase_order_id) REFERENCES purchase_orders(id),
        FOREIGN KEY(location_id) REFERENCES stock_locations(id)
      )
    ''');
    await db.execute('''
      CREATE TABLE purchase_receipt_lines (
        id TEXT PRIMARY KEY,
        receipt_id TEXT NOT NULL,
        purchase_order_line_id TEXT NOT NULL,
        product_id TEXT NOT NULL,
        quantity REAL NOT NULL CHECK(quantity > 0),
        FOREIGN KEY(receipt_id) REFERENCES purchase_receipts(id) ON DELETE CASCADE,
        FOREIGN KEY(purchase_order_line_id) REFERENCES purchase_order_lines(id),
        FOREIGN KEY(product_id) REFERENCES products(id)
      )
    ''');
    await db.execute(
        'CREATE INDEX idx_receipts_order ON purchase_receipts(purchase_order_id, received_at)');
  }
}
