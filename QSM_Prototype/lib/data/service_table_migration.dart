import 'package:sqflite/sqflite.dart';

Future<void> migrateServiceTablesV37(DatabaseExecutor db) async {
  await db.execute(
      'ALTER TABLE sales_documents ADD COLUMN service_table TEXT');
  await db.execute('''
    CREATE UNIQUE INDEX idx_sales_open_service_table
    ON sales_documents(service_table COLLATE NOCASE)
    WHERE document_type = 'SALE' AND status = 'DRAFT' AND service_table IS NOT NULL
  ''');
}
