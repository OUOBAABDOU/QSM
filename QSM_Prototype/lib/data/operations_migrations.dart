import 'package:sqflite/sqflite.dart';

Future<void> migrateStockTraceability(DatabaseExecutor db) async {
  await db.execute('''
    CREATE TABLE stock_lots (
      id TEXT PRIMARY KEY,
      product_id TEXT NOT NULL REFERENCES products(id),
      lot_number TEXT NOT NULL COLLATE NOCASE,
      manufacture_date TEXT, expiry_date TEXT,
      supplier_id TEXT REFERENCES suppliers(id), received_at TEXT NOT NULL, notes TEXT,
      UNIQUE(product_id, lot_number)
    )
  ''');
  await db.execute('''
    CREATE TABLE stock_serial_numbers (
      id TEXT PRIMARY KEY,
      product_id TEXT NOT NULL REFERENCES products(id),
      serial_number TEXT NOT NULL COLLATE NOCASE,
      lot_id TEXT REFERENCES stock_lots(id),
      current_location_id TEXT REFERENCES stock_locations(id),
      status TEXT NOT NULL CHECK(status IN ('IN_STOCK','IN_TRANSIT','SOLD','OUT')),
      created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
      UNIQUE(product_id, serial_number)
    )
  ''');
  await db.execute('''
    CREATE TABLE stock_alert_rules (
      product_id TEXT NOT NULL REFERENCES products(id),
      location_id TEXT NOT NULL REFERENCES stock_locations(id),
      minimum_quantity REAL NOT NULL CHECK(minimum_quantity >= 0),
      maximum_quantity REAL CHECK(maximum_quantity >= minimum_quantity),
      expiry_warning_days INTEGER NOT NULL DEFAULT 30 CHECK(expiry_warning_days >= 0),
      PRIMARY KEY(product_id, location_id)
    )
  ''');
  await db.execute(
      'ALTER TABLE stock_movements ADD COLUMN lot_id TEXT REFERENCES stock_lots(id)');
  await db.execute(
      'ALTER TABLE stock_movements ADD COLUMN serial_id TEXT REFERENCES stock_serial_numbers(id)');
  await db
      .execute('ALTER TABLE stock_movements ADD COLUMN source_line_id TEXT');
  await db.execute(
      'CREATE INDEX idx_stock_trace ON stock_movements(product_id, lot_id, serial_id)');
  await db.execute(
      'CREATE INDEX idx_stock_source_line ON stock_movements(source_line_id, movement_type)');
}

Future<void> migrateOperationKeys(DatabaseExecutor db) async {
  await db.execute(
      'CREATE TABLE qsm_settings (key TEXT PRIMARY KEY, value TEXT NOT NULL)');
  await db.execute('''
    CREATE TABLE qsm_operation_keys (
      scope TEXT NOT NULL, request_key TEXT NOT NULL, result_id TEXT NOT NULL,
      payload_hash TEXT NOT NULL, actor_id TEXT, created_at TEXT NOT NULL,
      PRIMARY KEY(scope, request_key)
    )
  ''');
  await db.execute(
      'CREATE UNIQUE INDEX idx_qsm_session_token ON qsm_sessions(token_hash)');
}

Future<void> linkExistingContacts(DatabaseExecutor db) async {
  for (final (table, codeColumn, role, prefix) in [
    ('customers', 'customer_code', 'CUSTOMER', 'CLI'),
    ('suppliers', 'code', 'SUPPLIER', 'FOUR'),
  ]) {
    final partyType = table == 'customers'
        ? "CASE customer_type WHEN 'COMPANY' THEN 'COMPANY' ELSE 'PERSON' END"
        : "'COMPANY'";
    await db.execute(
        'ALTER TABLE $table ADD COLUMN party_id TEXT REFERENCES qsm_parties(id)');
    await db.execute('''
      INSERT INTO qsm_parties(id, party_code, party_type, display_name, phone, email, tax_identifier,
        notes, is_active, created_at, updated_at)
      SELECT '$prefix:' || id, '$prefix:' || $codeColumn, $partyType, name, phone, email, tax_number,
        notes, active, created_at, updated_at FROM $table
    ''');
    await db.execute("UPDATE $table SET party_id = '$prefix:' || id");
    await db.execute('''
      INSERT INTO qsm_party_roles(party_id, role_code, created_at)
      SELECT party_id, '$role', created_at FROM $table
    ''');
    await db.execute('''
      INSERT INTO qsm_party_addresses(id, party_id, line1, is_default)
      SELECT party_id || ':address', party_id, address, 1 FROM $table
      WHERE address IS NOT NULL AND trim(address) != ''
    ''');
    final insertedType = table == 'customers'
        ? "CASE NEW.customer_type WHEN 'COMPANY' THEN 'COMPANY' ELSE 'PERSON' END"
        : "'COMPANY'";
    await db.execute('''
      CREATE TRIGGER qsm_link_$table AFTER INSERT ON $table
      WHEN NEW.party_id IS NULL
      BEGIN
        INSERT INTO qsm_parties(id, party_code, party_type, display_name, phone, email,
          tax_identifier, notes, is_active, created_at, updated_at)
        VALUES ('$prefix:' || NEW.id, '$prefix:' || NEW.$codeColumn, $insertedType, NEW.name,
          NEW.phone, NEW.email, NEW.tax_number, NEW.notes, NEW.active, NEW.created_at, NEW.updated_at);
        UPDATE $table SET party_id = '$prefix:' || NEW.id WHERE id = NEW.id;
        INSERT INTO qsm_party_roles(party_id, role_code, created_at)
          VALUES ('$prefix:' || NEW.id, '$role', NEW.created_at);
        INSERT INTO qsm_party_addresses(id, party_id, line1, is_default)
          SELECT '$prefix:' || NEW.id || ':address', '$prefix:' || NEW.id, NEW.address, 1
          WHERE NEW.address IS NOT NULL AND trim(NEW.address) != '';
      END
    ''');
    await db.execute('''
      CREATE TRIGGER qsm_refresh_$table AFTER UPDATE OF name, phone, email, tax_number, notes ON $table
      WHEN NEW.party_id IS NOT NULL
      BEGIN
        UPDATE qsm_parties SET display_name = NEW.name, phone = NEW.phone, email = NEW.email,
          tax_identifier = NEW.tax_number, notes = NEW.notes, updated_at = NEW.updated_at
        WHERE id = NEW.party_id;
      END
    ''');
    await db
        .execute('CREATE UNIQUE INDEX idx_${table}_party ON $table(party_id)');
  }
}

Future<void> migrateSupplierReturns(DatabaseExecutor db) async {
  await db.execute('''
    CREATE TABLE purchase_returns (
      id TEXT PRIMARY KEY, number TEXT NOT NULL UNIQUE COLLATE NOCASE,
      receipt_line_id TEXT NOT NULL REFERENCES purchase_receipt_lines(id),
      location_id TEXT NOT NULL REFERENCES stock_locations(id),
      quantity REAL NOT NULL CHECK(quantity > 0),
      credit_minor INTEGER NOT NULL CHECK(credit_minor >= 0),
      reason TEXT NOT NULL, created_by TEXT, created_at TEXT NOT NULL
    )
  ''');
  await db.execute(
      'CREATE INDEX idx_purchase_returns_line ON purchase_returns(receipt_line_id)');
}

Future<void> migratePos(DatabaseExecutor db) async {
  await db.execute('''
    ALTER TABLE sales_documents ADD COLUMN cash_session_id TEXT REFERENCES cash_sessions(id)
  ''');
  await db.execute('''
    CREATE TABLE sale_returns (
      id TEXT PRIMARY KEY, number TEXT NOT NULL UNIQUE COLLATE NOCASE,
      sale_line_id TEXT NOT NULL REFERENCES sales_document_lines(id),
      session_id TEXT REFERENCES cash_sessions(id),
      quantity REAL NOT NULL CHECK(quantity > 0),
      credit_minor INTEGER NOT NULL CHECK(credit_minor >= 0),
      refund_minor INTEGER NOT NULL CHECK(refund_minor >= 0 AND refund_minor <= credit_minor),
      disposition TEXT NOT NULL CHECK(disposition IN ('RESTOCK','DAMAGED','QUARANTINE')),
      lot_id TEXT REFERENCES stock_lots(id), serial_id TEXT REFERENCES stock_serial_numbers(id),
      reason TEXT NOT NULL, created_by TEXT, created_at TEXT NOT NULL
    )
  ''');
  await db.execute(
      'CREATE INDEX idx_sale_returns_line ON sale_returns(sale_line_id)');
}

Future<void> migrateExpenses(DatabaseExecutor db) async {
  await db.execute('''
    CREATE TABLE cash_expenses (
      id TEXT PRIMARY KEY, session_id TEXT NOT NULL REFERENCES cash_sessions(id),
      amount_minor INTEGER NOT NULL CHECK(amount_minor > 0),
      category TEXT NOT NULL, description TEXT NOT NULL, receipt_reference TEXT,
      status TEXT NOT NULL CHECK(status IN ('PENDING','APPROVED','REJECTED','PAID')),
      created_by TEXT, created_at TEXT NOT NULL, decided_by TEXT, decided_at TEXT,
      decision_note TEXT, paid_at TEXT,
      paid_transaction_id TEXT UNIQUE REFERENCES cash_transactions(id)
    )
  ''');
  await db.execute(
      'CREATE INDEX idx_cash_expense_session ON cash_expenses(session_id, created_at)');
}

Future<void> migrateInventory(DatabaseExecutor db) async {
  await db.execute('''
    CREATE TABLE stock_counts (
      id TEXT PRIMARY KEY, number TEXT NOT NULL UNIQUE COLLATE NOCASE,
      location_id TEXT NOT NULL REFERENCES stock_locations(id),
      status TEXT NOT NULL CHECK(status IN ('COUNTING','POSTED','CANCELLED')),
      created_by TEXT, created_at TEXT NOT NULL, posted_by TEXT, posted_at TEXT
    )
  ''');
  await db.execute('''
    CREATE TABLE stock_count_lines (
      id TEXT PRIMARY KEY, count_id TEXT NOT NULL REFERENCES stock_counts(id),
      product_id TEXT NOT NULL REFERENCES products(id),
      theoretical_quantity REAL NOT NULL,
      counted_quantity REAL CHECK(counted_quantity >= 0), note TEXT,
      UNIQUE(count_id, product_id)
    )
  ''');
  await db.execute('''
    CREATE TABLE stock_transfer_headers (
      id TEXT PRIMARY KEY, number TEXT NOT NULL UNIQUE COLLATE NOCASE,
      source_location_id TEXT NOT NULL REFERENCES stock_locations(id),
      destination_location_id TEXT NOT NULL REFERENCES stock_locations(id),
      status TEXT NOT NULL CHECK(status IN ('DRAFT','SHIPPED','PARTIALLY_RECEIVED','RECEIVED','CANCELLED')),
      created_by TEXT, created_at TEXT NOT NULL, shipped_at TEXT, received_at TEXT,
      CHECK(source_location_id != destination_location_id)
    )
  ''');
  await db.execute('''
    CREATE TABLE stock_transfer_lines (
      id TEXT PRIMARY KEY, transfer_id TEXT NOT NULL REFERENCES stock_transfer_headers(id),
      product_id TEXT NOT NULL REFERENCES products(id),
      quantity REAL NOT NULL CHECK(quantity > 0),
      received REAL NOT NULL DEFAULT 0 CHECK(received >= 0 AND received <= quantity)
    )
  ''');
  await db.execute(
      'CREATE INDEX idx_stock_transfer_lines ON stock_transfer_lines(transfer_id)');
}
