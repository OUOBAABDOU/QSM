import 'package:sqflite/sqflite.dart';

import 'store_sync_migration.dart';

Future<void> migrateSharedPurchases(DatabaseExecutor db) async {
  await expandStoreOutgoingOperations(db);
  await db.execute('''
    ALTER TABLE purchase_orders ADD COLUMN store_position INTEGER CHECK(store_position > 0)
  ''');
  await db.execute('ALTER TABLE purchase_orders ADD COLUMN shared_store_id TEXT');
  await db.execute('''
    ALTER TABLE qsm_starting_stock ADD COLUMN purchases_position INTEGER CHECK(purchases_position >= 0)
  ''');
  await db.execute('''
    CREATE INDEX idx_purchase_orders_store_position ON purchase_orders(store_position)
  ''');
}
