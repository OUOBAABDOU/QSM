import 'package:sqflite/sqflite.dart';

Future<void> migrateProductImageV36(DatabaseExecutor db) async {
  await db.execute('ALTER TABLE products ADD COLUMN image_data BLOB');
}
