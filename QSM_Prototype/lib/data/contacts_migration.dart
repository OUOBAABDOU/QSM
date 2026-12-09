import 'package:sqflite/sqflite.dart';

class ContactsMigration {
  static Future<void> up(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS qsm_parties (
        id TEXT PRIMARY KEY,
        party_code TEXT NOT NULL UNIQUE,
        party_type TEXT NOT NULL CHECK(party_type IN ('PERSON','COMPANY')),
        display_name TEXT NOT NULL,
        legal_name TEXT,
        phone TEXT,
        alternate_phone TEXT,
        email TEXT,
        tax_identifier TEXT,
        notes TEXT,
        is_active INTEGER NOT NULL DEFAULT 1,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS qsm_party_roles (
        party_id TEXT NOT NULL,
        role_code TEXT NOT NULL CHECK(role_code IN ('CUSTOMER','SUPPLIER')),
        created_at TEXT NOT NULL,
        PRIMARY KEY(party_id, role_code),
        FOREIGN KEY(party_id) REFERENCES qsm_parties(id)
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS qsm_party_addresses (
        id TEXT PRIMARY KEY,
        party_id TEXT NOT NULL,
        address_type TEXT NOT NULL DEFAULT 'MAIN',
        line1 TEXT NOT NULL,
        line2 TEXT,
        city TEXT,
        region TEXT,
        postal_code TEXT,
        country_code TEXT,
        is_default INTEGER NOT NULL DEFAULT 0,
        FOREIGN KEY(party_id) REFERENCES qsm_parties(id)
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS qsm_ledger_accounts (
        id TEXT PRIMARY KEY,
        party_id TEXT NOT NULL,
        account_type TEXT NOT NULL CHECK(account_type IN ('CUSTOMER','SUPPLIER')),
        currency_code TEXT NOT NULL,
        created_at TEXT NOT NULL,
        UNIQUE(party_id, account_type, currency_code),
        FOREIGN KEY(party_id) REFERENCES qsm_parties(id)
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS qsm_ledger_entries (
        id TEXT PRIMARY KEY,
        account_id TEXT NOT NULL,
        entry_type TEXT NOT NULL,
        amount_minor INTEGER NOT NULL CHECK(amount_minor > 0),
        signed_amount_minor INTEGER NOT NULL,
        source_type TEXT,
        source_id TEXT,
        description TEXT,
        created_by TEXT,
        created_at TEXT NOT NULL,
        FOREIGN KEY(account_id) REFERENCES qsm_ledger_accounts(id)
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS qsm_settlements (
        id TEXT PRIMARY KEY,
        party_id TEXT NOT NULL,
        account_type TEXT NOT NULL CHECK(account_type IN ('CUSTOMER','SUPPLIER')),
        direction TEXT NOT NULL CHECK(direction IN ('RECEIPT','PAYMENT')),
        amount_minor INTEGER NOT NULL CHECK(amount_minor > 0),
        currency_code TEXT NOT NULL,
        payment_method TEXT NOT NULL,
        reference TEXT,
        note TEXT,
        status TEXT NOT NULL DEFAULT 'POSTED'
          CHECK(status IN ('POSTED','REVERSED')),
        created_by TEXT,
        created_at TEXT NOT NULL,
        FOREIGN KEY(party_id) REFERENCES qsm_parties(id)
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS qsm_settlement_allocations (
        id TEXT PRIMARY KEY,
        settlement_id TEXT NOT NULL,
        ledger_entry_id TEXT NOT NULL,
        amount_minor INTEGER NOT NULL CHECK(amount_minor > 0),
        FOREIGN KEY(settlement_id) REFERENCES qsm_settlements(id),
        FOREIGN KEY(ledger_entry_id) REFERENCES qsm_ledger_entries(id)
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS qsm_contacts_audit (
        id TEXT PRIMARY KEY,
        actor_user_id TEXT,
        action TEXT NOT NULL,
        entity_type TEXT NOT NULL,
        entity_id TEXT NOT NULL,
        details TEXT,
        created_at TEXT NOT NULL
      )
    ''');

    await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_parties_name ON qsm_parties(display_name)');
    await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_ledger_account_date ON qsm_ledger_entries(account_id, created_at)');
    await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_settlement_party_date ON qsm_settlements(party_id, created_at)');
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS qsm_contacts_audit_no_update
      BEFORE UPDATE ON qsm_contacts_audit
      BEGIN SELECT RAISE(ABORT, 'Audit log is append-only'); END
    ''');
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS qsm_contacts_audit_no_delete
      BEFORE DELETE ON qsm_contacts_audit
      BEGIN SELECT RAISE(ABORT, 'Audit log is append-only'); END
    ''');
  }
}
