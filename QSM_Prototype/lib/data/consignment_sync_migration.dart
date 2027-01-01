import 'package:sqflite/sqflite.dart';

import 'store_sync_migration.dart';

Future<void> migrateConsignmentSyncV40(DatabaseExecutor db) async {
  await expandStoreOutgoingOperations(
    db,
    customers: true,
    transfers: true,
    adjustments: true,
    deliveries: true,
    consignment: true,
  );
  await db.execute('''
    CREATE TABLE sale_consignment_returns (
      id TEXT PRIMARY KEY,
      consignment_line_id TEXT NOT NULL REFERENCES sale_consignment_lines(id),
      quantity REAL NOT NULL CHECK(quantity > 0),
      amount_minor INTEGER NOT NULL CHECK(amount_minor > 0),
      settlement TEXT NOT NULL CHECK(settlement IN ('cash','account','writeoff')),
      reason TEXT NOT NULL,
      cash_transaction_id TEXT REFERENCES cash_transactions(id),
      account_entry_id TEXT REFERENCES consignment_account_entries(id),
      operation_id TEXT UNIQUE,
      store_id TEXT,
      created_by TEXT,
      created_at TEXT NOT NULL
    )
  ''');
  await db.execute('CREATE INDEX idx_sale_consignment_returns_line ON sale_consignment_returns(consignment_line_id, created_at)');
}

Future<void> migrateConsignmentSyncV41(DatabaseExecutor db) async {
  await db.execute(
      'ALTER TABLE qsm_store_customer_entries ADD COLUMN sale_id TEXT');
  await db.execute('''
    CREATE INDEX idx_store_customer_entries_sale
    ON qsm_store_customer_entries(sale_id, description)
  ''');
}

Future<void> migrateConsignmentSyncV42(DatabaseExecutor db) async {
  await db.execute('''
    ALTER TABLE sale_consignment_returns
    ADD COLUMN credit_minor INTEGER NOT NULL DEFAULT 0
  ''');
  await db.execute('''
    ALTER TABLE sale_consignment_returns
    ADD COLUMN writeoff_minor INTEGER NOT NULL DEFAULT 0
  ''');
  await db.execute('''
    UPDATE sale_consignment_returns SET credit_minor = amount_minor
    WHERE settlement = 'account' AND account_entry_id IS NOT NULL
  ''');
  await db.execute('''
    UPDATE sale_consignment_returns SET writeoff_minor = amount_minor
    WHERE settlement = 'writeoff'
  ''');
}
