import 'package:sqflite/sqflite.dart';

Future<void> migrateSupplierBillingV7ToV8(DatabaseExecutor db) async {
  await db.execute(
      'ALTER TABLE purchase_orders ADD COLUMN destination_location_id TEXT REFERENCES stock_locations(id)');
  await db.execute(
      'ALTER TABLE purchase_order_lines ADD COLUMN tax_rate REAL NOT NULL DEFAULT 0 CHECK(tax_rate BETWEEN 0 AND 100)');
  await db.execute('ALTER TABLE purchase_order_lines ADD COLUMN note TEXT');
  await db.execute('ALTER TABLE purchase_receipts ADD COLUMN received_by TEXT');
  await db.execute(
      'ALTER TABLE purchase_receipt_lines ADD COLUMN stock_movement_id TEXT REFERENCES stock_movements(id)');
  await db.execute('ALTER TABLE purchase_receipt_lines ADD COLUMN note TEXT');

  await db.execute('''
    CREATE TABLE supplier_invoices (
      id TEXT PRIMARY KEY, invoice_number TEXT NOT NULL COLLATE NOCASE,
      supplier_id TEXT NOT NULL REFERENCES suppliers(id),
      purchase_order_id TEXT REFERENCES purchase_orders(id),
      invoice_date TEXT NOT NULL, due_date TEXT, notes TEXT, created_at TEXT NOT NULL,
      status TEXT NOT NULL CHECK(status IN ('VALIDATED','PARTIALLY_PAID','PAID','CANCELLED')),
      subtotal_minor INTEGER NOT NULL CHECK(subtotal_minor >= 0),
      tax_minor INTEGER NOT NULL CHECK(tax_minor >= 0),
      total_minor INTEGER NOT NULL CHECK(total_minor = subtotal_minor + tax_minor),
      UNIQUE(supplier_id, invoice_number)
    )
  ''');
  await db.execute('''
    CREATE TABLE supplier_invoice_lines (
      id TEXT PRIMARY KEY, invoice_id TEXT NOT NULL REFERENCES supplier_invoices(id),
      product_id TEXT REFERENCES products(id), description TEXT NOT NULL,
      quantity REAL NOT NULL CHECK(quantity > 0), unit_price REAL NOT NULL CHECK(unit_price >= 0),
      tax_rate REAL NOT NULL CHECK(tax_rate BETWEEN 0 AND 100),
      subtotal_minor INTEGER NOT NULL CHECK(subtotal_minor >= 0),
      tax_minor INTEGER NOT NULL CHECK(tax_minor >= 0)
    )
  ''');
  await db.execute('''
    CREATE TABLE supplier_payments (
      id TEXT PRIMARY KEY, invoice_id TEXT NOT NULL REFERENCES supplier_invoices(id),
      amount_minor INTEGER NOT NULL CHECK(amount_minor > 0), payment_method TEXT NOT NULL,
      reference TEXT, paid_at TEXT NOT NULL, recorded_by TEXT, notes TEXT
    )
  ''');
  await db.execute('''
    CREATE TABLE purchase_audit_events (
      id TEXT PRIMARY KEY, entity_type TEXT NOT NULL, entity_id TEXT NOT NULL,
      action TEXT NOT NULL, details TEXT, actor_id TEXT, created_at TEXT NOT NULL
    )
  ''');
  await db.execute(
      'CREATE INDEX idx_supplier_invoice_supplier ON supplier_invoices(supplier_id, invoice_date)');
  await db.execute(
      'CREATE INDEX idx_supplier_invoice_lines_invoice ON supplier_invoice_lines(invoice_id)');
  await db.execute(
      'CREATE INDEX idx_supplier_payment_invoice ON supplier_payments(invoice_id, paid_at)');
}
