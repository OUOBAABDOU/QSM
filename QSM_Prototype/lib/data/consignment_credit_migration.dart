import 'package:sqflite/sqflite.dart';

Future<void> migrateConsignmentCreditV39(DatabaseExecutor db) async {
  await db.execute('''
    CREATE TABLE consignment_account_entries (
      id TEXT PRIMARY KEY,
      customer_id TEXT NOT NULL REFERENCES customers(id),
      entry_type TEXT NOT NULL CHECK(entry_type IN ('credit','apply','redeem','writeoff')),
      amount_minor INTEGER NOT NULL CHECK(amount_minor > 0),
      sale_id TEXT REFERENCES sales_documents(id),
      consignment_line_id TEXT REFERENCES sale_consignment_lines(id),
      created_by TEXT,
      created_at TEXT NOT NULL
    )
  ''');
  await db.execute('CREATE INDEX idx_consignment_account_customer ON consignment_account_entries(customer_id, created_at)');
}
