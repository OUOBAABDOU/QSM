import 'package:sqflite/sqflite.dart';

const qsmDatabaseApplicationId = 0x51534d31;
const localBackupMinimumSchemaVersion = 17;

Future<void> migrateLocalDocuments(DatabaseExecutor db) async {
  await db.execute('PRAGMA application_id = $qsmDatabaseApplicationId');
  await db.execute('''
    CREATE TABLE commercial_document_sequences (
      kind TEXT PRIMARY KEY NOT NULL CHECK(kind IN ('invoice','receipt','creditNote')),
      last_issued INTEGER NOT NULL CHECK(last_issued > 0)
    )
  ''');
  await db.execute('''
    CREATE TABLE commercial_documents (
      kind TEXT NOT NULL CHECK(kind IN ('invoice','receipt','creditNote')),
      source_id TEXT NOT NULL,
      sequence INTEGER NOT NULL CHECK(sequence > 0),
      snapshot_json TEXT NOT NULL,
      created_by TEXT NOT NULL REFERENCES qsm_users(id),
      created_at TEXT NOT NULL,
      PRIMARY KEY(kind, source_id),
      UNIQUE(kind, sequence)
    )
  ''');
  for (final action in ['UPDATE', 'DELETE']) {
    await db.execute('''
      CREATE TRIGGER commercial_documents_no_${action.toLowerCase()}
      BEFORE $action ON commercial_documents
      BEGIN SELECT RAISE(ABORT, 'Un document émis doit être conservé'); END
    ''');
  }

  const permissions = {
    'documents.issue': 'Émettre et imprimer les documents commerciaux',
    'backup.manage': 'Gérer les sauvegardes locales',
  };
  for (final permission in permissions.entries) {
    await db.insert('qsm_permissions', {
      'code': permission.key,
      'label': permission.value,
    });
  }
  for (final role in ['OWNER', 'MANAGER', 'CASHIER']) {
    await db.insert('qsm_role_permissions', {
      'role_id': role,
      'permission_code': 'documents.issue',
    });
  }
  await db.insert('qsm_role_permissions', {
    'role_id': 'OWNER',
    'permission_code': 'backup.manage',
  });
}
