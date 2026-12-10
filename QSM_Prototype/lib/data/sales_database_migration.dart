import 'package:sqflite/sqflite.dart';

class SalesDatabaseMigration {
  static Future<void> migrateV20ToV21(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE sale_stock_reservations (
        id TEXT PRIMARY KEY,
        sale_line_id TEXT NOT NULL REFERENCES sales_document_lines(id) ON DELETE CASCADE,
        lot_id TEXT REFERENCES stock_lots(id),
        serial_id TEXT UNIQUE REFERENCES stock_serial_numbers(id),
        quantity REAL NOT NULL CHECK(quantity > 0 AND (serial_id IS NULL OR quantity = 1))
      )
    ''');
    await db.execute(
        'CREATE INDEX idx_sale_reservations_line ON sale_stock_reservations(sale_line_id)');
    await db.execute('''
      CREATE VIEW sale_reserved_stock AS
      SELECT l.product_id, d.location_id, r.lot_id, r.serial_id, r.quantity
      FROM sale_stock_reservations r
      JOIN sales_document_lines l ON l.id = r.sale_line_id
      JOIN sales_documents d ON d.id = l.document_id
    ''');
  }

  static Future<void> migrateV3ToV4(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE customers (
        id TEXT PRIMARY KEY,
        customer_code TEXT NOT NULL COLLATE NOCASE UNIQUE,
        customer_type TEXT NOT NULL DEFAULT 'INDIVIDUAL'
          CHECK(customer_type IN ('INDIVIDUAL','COMPANY')),
        name TEXT NOT NULL,
        phone TEXT, email TEXT, address TEXT, tax_number TEXT,
        credit_limit REAL NOT NULL DEFAULT 0 CHECK(credit_limit >= 0),
        active INTEGER NOT NULL DEFAULT 1,
        notes TEXT, created_at TEXT NOT NULL, updated_at TEXT NOT NULL
      )
    ''');
    await db.execute('CREATE INDEX idx_customers_name ON customers(name)');
    await db.execute('''
      CREATE TABLE sales_documents (
        id TEXT PRIMARY KEY,
        document_number TEXT NOT NULL COLLATE NOCASE UNIQUE,
        document_type TEXT NOT NULL CHECK(document_type IN ('QUOTE','SALE')),
        sale_channel TEXT CHECK(sale_channel IN ('RETAIL','WHOLESALE')),
        payment_mode TEXT CHECK(payment_mode IN ('CASH','CREDIT')),
        customer_id TEXT, location_id TEXT,
        document_date TEXT NOT NULL, valid_until TEXT,
        status TEXT NOT NULL DEFAULT 'DRAFT'
          CHECK(status IN ('DRAFT','VALIDATED','CONVERTED','CANCELLED')),
        subtotal REAL NOT NULL DEFAULT 0 CHECK(subtotal >= 0),
        discount_total REAL NOT NULL DEFAULT 0 CHECK(discount_total >= 0),
        tax_total REAL NOT NULL DEFAULT 0 CHECK(tax_total >= 0),
        grand_total REAL NOT NULL DEFAULT 0 CHECK(grand_total >= 0),
        notes TEXT, created_by TEXT, validated_at TEXT,
        created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
        FOREIGN KEY(customer_id) REFERENCES customers(id),
        FOREIGN KEY(location_id) REFERENCES stock_locations(id)
      )
    ''');
    await db.execute(
        'CREATE INDEX idx_sales_customer_date ON sales_documents(customer_id, document_date)');
    await db.execute('''
      CREATE TABLE sales_document_lines (
        id TEXT PRIMARY KEY, document_id TEXT NOT NULL,
        product_id TEXT NOT NULL,
        quantity REAL NOT NULL CHECK(quantity > 0),
        unit_price REAL NOT NULL CHECK(unit_price >= 0),
        discount_rate REAL NOT NULL DEFAULT 0 CHECK(discount_rate BETWEEN 0 AND 100),
        tax_rate REAL NOT NULL DEFAULT 0 CHECK(tax_rate BETWEEN 0 AND 100),
        line_subtotal REAL NOT NULL CHECK(line_subtotal >= 0),
        line_discount REAL NOT NULL CHECK(line_discount >= 0),
        line_tax REAL NOT NULL CHECK(line_tax >= 0),
        line_total REAL NOT NULL CHECK(line_total >= 0),
        FOREIGN KEY(document_id) REFERENCES sales_documents(id) ON DELETE CASCADE,
        FOREIGN KEY(product_id) REFERENCES products(id)
      )
    ''');
    await db.execute(
        'CREATE INDEX idx_sales_lines_document ON sales_document_lines(document_id)');
    await db.execute('''
      CREATE TABLE document_relations (
        id TEXT PRIMARY KEY,
        source_document_id TEXT NOT NULL,
        target_document_id TEXT NOT NULL,
        relation_type TEXT NOT NULL CHECK(relation_type = 'QUOTE_TO_SALE'),
        created_at TEXT NOT NULL,
        FOREIGN KEY(source_document_id) REFERENCES sales_documents(id),
        FOREIGN KEY(target_document_id) REFERENCES sales_documents(id),
        UNIQUE(source_document_id, target_document_id, relation_type)
      )
    ''');
  }
}
