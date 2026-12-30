import 'package:sqflite/sqflite.dart';

import '../models/product.dart';

Future<void> migrateActivityConfiguration(DatabaseExecutor db) async {
  await db.execute(
      'ALTER TABLE categories ADD COLUMN active INTEGER NOT NULL DEFAULT 1');
  await db.execute('''
    CREATE TABLE activity_units (
      name TEXT PRIMARY KEY COLLATE NOCASE,
      active INTEGER NOT NULL DEFAULT 1
    )
  ''');
  final existing = await db.rawQuery('SELECT DISTINCT unit FROM products');
  for (final unit in {
    ...productUnits,
    for (final row in existing) row['unit'] as String
  }) {
    await db.insert('activity_units', {'name': unit},
        conflictAlgorithm: ConflictAlgorithm.ignore);
  }
  await db.execute('''
    CREATE TABLE product_field_definitions (
      id TEXT PRIMARY KEY,
      name TEXT NOT NULL COLLATE NOCASE UNIQUE,
      kind TEXT NOT NULL CHECK(kind IN ('text', 'number')),
      active INTEGER NOT NULL DEFAULT 1
    )
  ''');
  await db.execute('''
    CREATE TABLE product_field_values (
      product_id TEXT NOT NULL REFERENCES products(id),
      field_id TEXT NOT NULL REFERENCES product_field_definitions(id),
      value TEXT NOT NULL,
      PRIMARY KEY(product_id, field_id)
    )
  ''');
}
