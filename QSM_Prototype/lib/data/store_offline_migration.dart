import 'package:sqflite/sqflite.dart';

const manageStoreSyncPermission = 'store.sync.manage';

Future<void> migrateStoreOffline(DatabaseExecutor db) async {
  await db
      .execute('ALTER TABLE qsm_outgoing_operations ADD COLUMN evidence TEXT');
  await db.execute('''
    CREATE TABLE qsm_offline_stock (
      device_id TEXT NOT NULL,
      register_id TEXT NOT NULL,
      product_id TEXT NOT NULL,
      location_id TEXT NOT NULL,
      granted_micros INTEGER NOT NULL CHECK(granted_micros > 0),
      used_micros INTEGER NOT NULL DEFAULT 0 CHECK(used_micros >= 0 AND used_micros <= granted_micros),
      valid INTEGER NOT NULL DEFAULT 1 CHECK(valid IN (0, 1)),
      PRIMARY KEY(device_id, register_id, product_id, location_id)
    )
  ''');
  await db.execute('''
    CREATE TABLE qsm_store_conflicts (
      id TEXT PRIMARY KEY NOT NULL,
      store_id TEXT NOT NULL,
      device_id TEXT NOT NULL,
      operation_id TEXT NOT NULL,
      direction TEXT NOT NULL CHECK(direction IN ('INCOMING', 'OUTGOING')),
      reference TEXT NOT NULL,
      author TEXT NOT NULL,
      reason TEXT NOT NULL,
      evidence TEXT NOT NULL,
      retryable INTEGER NOT NULL CHECK(retryable IN (0, 1)),
      reported INTEGER NOT NULL DEFAULT 0 CHECK(reported IN (0, 1)),
      checked_at TEXT,
      decision TEXT CHECK(decision IN ('RETRY', 'RESOLVED')),
      decision_note TEXT,
      decided_at TEXT,
      CHECK((decision IS NULL AND decision_note IS NULL AND decided_at IS NULL) OR
            (decision IS NOT NULL AND decision_note IS NOT NULL AND decided_at IS NOT NULL))
    )
  ''');
  await db.execute('''
    CREATE INDEX qsm_store_conflicts_operation
    ON qsm_store_conflicts(store_id, device_id, operation_id, direction)
  ''');
  await db.execute('''
    CREATE INDEX qsm_store_conflicts_sync
    ON qsm_store_conflicts(store_id, device_id, reported, decision)
  ''');
  await db.insert('qsm_permissions', {
    'code': manageStoreSyncPermission,
    'label':
        'Attribuer le stock hors réseau et traiter les conflits du magasin',
  });
  for (final role in ['OWNER', 'MANAGER']) {
    await db.insert('qsm_role_permissions', {
      'role_id': role,
      'permission_code': manageStoreSyncPermission,
    });
  }
}
