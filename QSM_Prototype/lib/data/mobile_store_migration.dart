import 'package:sqflite/sqflite.dart';

Future<void> migrateMobileStore(DatabaseExecutor db) async {
  await db
      .execute('ALTER TABLE qsm_store_devices ADD COLUMN tls_fingerprint TEXT');
  await db.execute('''
    CREATE TABLE qsm_mobile_host (
      singleton INTEGER PRIMARY KEY CHECK (singleton = 1),
      store_id TEXT NOT NULL,
      name TEXT NOT NULL,
      device_id TEXT NOT NULL,
      fingerprint TEXT NOT NULL,
      created_at TEXT NOT NULL
    )
  ''');
  await db.execute('''
    CREATE TABLE qsm_mobile_devices (
      id TEXT PRIMARY KEY,
      user_id TEXT NOT NULL REFERENCES qsm_users(id),
      name TEXT NOT NULL,
      paired_at TEXT NOT NULL
    )
  ''');
  await db.execute('''
    CREATE TABLE qsm_mobile_invitations (
      digest TEXT PRIMARY KEY,
      user_id TEXT NOT NULL REFERENCES qsm_users(id),
      expires_at TEXT NOT NULL,
      device_id TEXT REFERENCES qsm_mobile_devices(id)
    )
  ''');
  await db.execute('''
    CREATE TABLE qsm_mobile_tokens (
      digest TEXT PRIMARY KEY,
      user_id TEXT NOT NULL REFERENCES qsm_users(id),
      device_id TEXT REFERENCES qsm_mobile_devices(id),
      expires_at TEXT NOT NULL
    )
  ''');
  await db.execute('''
    CREATE TABLE qsm_mobile_balances (
      product_id TEXT NOT NULL,
      location_id TEXT NOT NULL,
      micros INTEGER NOT NULL CHECK (micros >= 0),
      PRIMARY KEY (product_id, location_id)
    )
  ''');
  await db.execute('''
    CREATE TABLE qsm_mobile_events (
      position INTEGER PRIMARY KEY,
      id TEXT NOT NULL UNIQUE,
      device_id TEXT NOT NULL REFERENCES qsm_mobile_devices(id),
      fingerprint TEXT NOT NULL,
      accepted_at TEXT NOT NULL,
      actor TEXT NOT NULL,
      operation TEXT NOT NULL
    )
  ''');
  await db.execute('''
    CREATE TABLE qsm_mobile_payments (
      id TEXT PRIMARY KEY,
      sale_id TEXT REFERENCES qsm_mobile_events(id),
      amount_minor INTEGER NOT NULL CHECK (amount_minor > 0)
    )
  ''');
  await db.execute(
      'CREATE INDEX qsm_mobile_payments_sale ON qsm_mobile_payments(sale_id)');
  await db.execute('''
    CREATE TABLE qsm_mobile_registers (
      device_id TEXT NOT NULL REFERENCES qsm_mobile_devices(id),
      register_id TEXT NOT NULL,
      name TEXT NOT NULL,
      location_id TEXT,
      active INTEGER NOT NULL DEFAULT 1,
      PRIMARY KEY (device_id, register_id)
    )
  ''');
  await db.execute('''
    CREATE TABLE qsm_mobile_quotas (
      device_id TEXT NOT NULL,
      register_id TEXT NOT NULL,
      product_id TEXT NOT NULL,
      location_id TEXT NOT NULL,
      granted INTEGER NOT NULL CHECK (granted > 0),
      used INTEGER NOT NULL DEFAULT 0 CHECK (used >= 0 AND used <= granted),
      PRIMARY KEY (device_id, register_id, product_id, location_id),
      FOREIGN KEY (device_id, register_id) REFERENCES qsm_mobile_registers(device_id, register_id)
    )
  ''');
  await db.execute(
      'CREATE INDEX qsm_mobile_quota_stock ON qsm_mobile_quotas(product_id, location_id)');
  await db.execute('''
    CREATE TABLE qsm_mobile_conflicts (
      id TEXT PRIMARY KEY,
      device_id TEXT NOT NULL REFERENCES qsm_mobile_devices(id),
      report TEXT NOT NULL,
      decision TEXT,
      decision_note TEXT,
      decided_at TEXT
    )
  ''');
}

Future<void> migrateMobileJoinRequests(DatabaseExecutor db) async {
  await db.execute('''
    CREATE TABLE qsm_mobile_join_requests (
      id TEXT PRIMARY KEY,
      digest TEXT NOT NULL,
      user_id TEXT NOT NULL REFERENCES qsm_users(id),
      device_id TEXT NOT NULL,
      device_name TEXT NOT NULL,
      token TEXT,
      token_expires_at TEXT,
      expires_at TEXT NOT NULL,
      created_at TEXT NOT NULL
    )
  ''');
  await db.execute(
      'CREATE INDEX qsm_mobile_join_requests_digest ON qsm_mobile_join_requests(digest)');
}
