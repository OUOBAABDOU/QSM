import 'package:sqflite/sqflite.dart';

Future<void> migrateCashV4ToV5(DatabaseExecutor db) async {
  await db.execute('''
    CREATE TABLE cash_registers (
      id TEXT PRIMARY KEY,
      name TEXT NOT NULL,
      location_id TEXT,
      is_active INTEGER NOT NULL DEFAULT 1,
      created_at TEXT NOT NULL,
      FOREIGN KEY (location_id) REFERENCES stock_locations(id)
    )
  ''');

  await db.execute('''
    CREATE TABLE cash_sessions (
      id TEXT PRIMARY KEY,
      cash_register_id TEXT NOT NULL,
      opened_by TEXT,
      opened_at TEXT NOT NULL,
      opening_amount_minor INTEGER NOT NULL DEFAULT 0,
      closed_by TEXT,
      closed_at TEXT,
      counted_amount_minor INTEGER,
      expected_amount_minor INTEGER,
      status TEXT NOT NULL DEFAULT 'open'
        CHECK (status IN ('open', 'closed')),
      FOREIGN KEY (cash_register_id) REFERENCES cash_registers(id)
    )
  ''');

  await db.execute('''
    CREATE TABLE cash_transactions (
      id TEXT PRIMARY KEY,
      session_id TEXT NOT NULL,
      cash_register_id TEXT NOT NULL,
      sale_id TEXT,
      customer_id TEXT,
      transaction_type TEXT NOT NULL
        CHECK (transaction_type IN ('payment', 'refund', 'cash_in', 'cash_out')),
      payment_method TEXT NOT NULL,
      amount_minor INTEGER NOT NULL CHECK (amount_minor > 0),
      reference TEXT,
      note TEXT,
      created_by TEXT,
      created_at TEXT NOT NULL,
      FOREIGN KEY (session_id) REFERENCES cash_sessions(id),
      FOREIGN KEY (cash_register_id) REFERENCES cash_registers(id),
      FOREIGN KEY (sale_id) REFERENCES sales_documents(id),
      FOREIGN KEY (customer_id) REFERENCES customers(id)
    )
  ''');

  await db.execute('''
    CREATE INDEX idx_cash_transactions_session
    ON cash_transactions(session_id, created_at)
  ''');
  await db.execute('''
    CREATE INDEX idx_cash_transactions_sale
    ON cash_transactions(sale_id)
  ''');
  await db.execute('''
    CREATE UNIQUE INDEX idx_cash_one_open_session
    ON cash_sessions(cash_register_id) WHERE status = 'open'
  ''');
  await db.insert('cash_registers', {
    'id': 'cash_register_main',
    'name': 'Caisse principale',
    'created_at': DateTime.now().toUtc().toIso8601String(),
  });
}
