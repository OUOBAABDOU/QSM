import 'package:sqflite/sqflite.dart';

class DeliveryDatabaseMigration {
  static Future<void> migrateV5ToV6(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE delivery_partners (
        id TEXT PRIMARY KEY,
        partner_type TEXT NOT NULL CHECK(partner_type IN ('INTERNAL_DRIVER','EXTERNAL_CARRIER')),
        name TEXT NOT NULL,
        phone TEXT,
        vehicle_info TEXT,
        company_name TEXT,
        active INTEGER NOT NULL DEFAULT 1,
        notes TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');
    await db.execute(
        'CREATE INDEX idx_delivery_partners_name ON delivery_partners(name)');
    await db.execute('''
      CREATE TABLE deliveries (
        id TEXT PRIMARY KEY,
        delivery_number TEXT NOT NULL COLLATE NOCASE UNIQUE,
        sale_document_id TEXT NOT NULL,
        partner_id TEXT,
        status TEXT NOT NULL DEFAULT 'PREPARING'
          CHECK(status IN ('PREPARING','IN_TRANSIT','DELIVERED','FAILED','CANCELLED')),
        recipient_name TEXT,
        recipient_phone TEXT,
        delivery_address TEXT NOT NULL,
        planned_at TEXT,
        dispatched_at TEXT,
        delivered_at TEXT,
        received_by TEXT,
        failure_reason TEXT,
        notes TEXT,
        created_by TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        FOREIGN KEY(sale_document_id) REFERENCES sales_documents(id),
        FOREIGN KEY(partner_id) REFERENCES delivery_partners(id)
      )
    ''');
    await db.execute(
        'CREATE INDEX idx_deliveries_sale ON deliveries(sale_document_id)');
    await db.execute(
        'CREATE INDEX idx_deliveries_status ON deliveries(status, planned_at)');
    await db.execute('''
      CREATE TABLE delivery_lines (
        id TEXT PRIMARY KEY,
        delivery_id TEXT NOT NULL,
        sale_line_id TEXT NOT NULL,
        quantity REAL NOT NULL CHECK(quantity > 0),
        FOREIGN KEY(delivery_id) REFERENCES deliveries(id) ON DELETE CASCADE,
        FOREIGN KEY(sale_line_id) REFERENCES sales_document_lines(id),
        UNIQUE(delivery_id, sale_line_id)
      )
    ''');
    await db.execute(
        'CREATE INDEX idx_delivery_lines_delivery ON delivery_lines(delivery_id)');
    await db.execute('''
      CREATE TABLE delivery_events (
        id TEXT PRIMARY KEY,
        delivery_id TEXT NOT NULL,
        old_status TEXT,
        new_status TEXT NOT NULL,
        event_note TEXT,
        event_by TEXT,
        event_at TEXT NOT NULL,
        FOREIGN KEY(delivery_id) REFERENCES deliveries(id)
      )
    ''');
    await db.execute(
        'CREATE INDEX idx_delivery_events_delivery ON delivery_events(delivery_id, event_at)');
  }
}
