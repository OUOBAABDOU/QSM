import 'package:sqflite/sqflite.dart';

import 'store_sync_migration.dart';

Future<bool> hasSharedCredit(DatabaseExecutor db) async =>
    (await db.rawQuery('''
      SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'qsm_store_credits'
    ''')).isNotEmpty;

Future<void> migrateSharedCredit(DatabaseExecutor db) async {
  await expandStoreOutgoingOperations(db, customers: true);
  await db.execute('ALTER TABLE customers ADD COLUMN store_customer_id TEXT');
  await db.execute('''
    ALTER TABLE customers ADD COLUMN credit_limit_minor INTEGER NOT NULL DEFAULT 0
      CHECK(credit_limit_minor >= 0)
  ''');
  await db.execute('''
    UPDATE customers SET credit_limit_minor = CAST(ROUND(credit_limit * 100) AS INTEGER)
  ''');
  await db.execute('''
    CREATE UNIQUE INDEX idx_customers_store_id ON customers(store_customer_id)
  ''');
  await db.execute('ALTER TABLE sales_documents ADD COLUMN credit_due_on TEXT');
  await db.execute('ALTER TABLE qsm_starting_stock ADD COLUMN customers_revision TEXT');
  await db.execute('''
    CREATE TABLE qsm_store_credits (
      id TEXT PRIMARY KEY NOT NULL,
      customer_id TEXT NOT NULL REFERENCES customers(id),
      reference TEXT NOT NULL COLLATE NOCASE UNIQUE,
      opened_minor INTEGER NOT NULL CHECK(opened_minor > 0),
      issued_at TEXT NOT NULL,
      due_on TEXT
    )
  ''');
  await db.execute('''
    CREATE INDEX idx_store_credits_customer ON qsm_store_credits(customer_id)
  ''');
  await db.execute('''
    CREATE TABLE qsm_store_credit_payments (
      id TEXT PRIMARY KEY NOT NULL,
      credit_id TEXT NOT NULL REFERENCES qsm_store_credits(id),
      amount_minor INTEGER NOT NULL CHECK(amount_minor > 0),
      payment_method TEXT NOT NULL,
      reference TEXT,
      recorded_at TEXT NOT NULL
    )
  ''');
  await db.execute('''
    CREATE INDEX idx_store_credit_payments_credit ON qsm_store_credit_payments(credit_id)
  ''');
  await db.execute('''
    CREATE VIEW qsm_store_credit_balances AS
    SELECT c.*, c.opened_minor - COALESCE((
      SELECT SUM(p.amount_minor) FROM qsm_store_credit_payments p WHERE p.credit_id = c.id
    ), 0) AS remaining_minor
    FROM qsm_store_credits c
  ''');
  await db.execute('''
    ALTER TABLE cash_transactions ADD COLUMN store_credit_id TEXT REFERENCES qsm_store_credits(id)
  ''');
  await db.execute('''
    CREATE TABLE qsm_credit_submissions (
      id TEXT PRIMARY KEY NOT NULL,
      cash_session_id TEXT NOT NULL REFERENCES cash_sessions(id),
      credit_id TEXT REFERENCES qsm_store_credits(id),
      customer_id TEXT NOT NULL REFERENCES customers(id),
      actor_user_id TEXT NOT NULL,
      created_at TEXT NOT NULL,
      due_on TEXT,
      tenders TEXT NOT NULL
    )
  ''');
  await db.execute('''
    CREATE INDEX idx_credit_submissions_session ON qsm_credit_submissions(cash_session_id)
  ''');
  await db.execute('''
    CREATE TABLE qsm_store_customer_entries (
      id TEXT PRIMARY KEY NOT NULL,
      customer_id TEXT NOT NULL REFERENCES customers(id),
      description TEXT NOT NULL,
      signed_minor INTEGER NOT NULL,
      recorded_at TEXT NOT NULL
    )
  ''');
  if ((await db.query('qsm_mobile_host', columns: ['store_id'])).isNotEmpty) {
    await seedHostCredits(db);
  }
}

/// Carry forward the unpaid amounts from the reference phone only.
Future<void> seedHostCredits(DatabaseExecutor db) => db.execute('''
  INSERT INTO qsm_store_credits(id, customer_id, reference, opened_minor, issued_at, due_on)
  SELECT id, customer_id, document_number, due_minor, sale_date, credit_due_on FROM (
    SELECT d.id, d.customer_id, d.document_number,
      COALESCE(d.validated_at, d.document_date) AS sale_date, d.credit_due_on,
      CAST(ROUND(d.grand_total * 100) AS INTEGER) -
        COALESCE((SELECT SUM(r.credit_minor) FROM sale_returns r
          JOIN sales_document_lines l ON l.id = r.sale_line_id WHERE l.document_id = d.id), 0) -
        COALESCE((SELECT SUM(CASE t.transaction_type
          WHEN 'payment' THEN t.amount_minor WHEN 'refund' THEN -t.amount_minor ELSE 0 END)
          FROM cash_transactions t WHERE t.sale_id = d.id), 0) AS due_minor
    FROM sales_documents d
    WHERE d.document_type = 'SALE' AND d.status = 'VALIDATED' AND d.customer_id IS NOT NULL
  )
  WHERE due_minor > 0
''');
