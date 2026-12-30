import 'package:sqflite/sqflite.dart';

/// Credit sales require a separate, explicit role grant.
Future<void> migrateUsagePolicyV35(DatabaseExecutor db) async {
  await db.delete(
    'qsm_role_permissions',
    where: "role_id = 'CASHIER' AND permission_code = 'sales.credit'",
  );
}
