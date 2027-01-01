import 'package:sqflite/sqflite.dart';

Future<void> migrateStoreSync(DatabaseExecutor db) async {
  await db.execute('''
    ALTER TABLE qsm_starting_stock ADD COLUMN feed_position INTEGER
    CHECK(feed_position >= 0)
  ''');
  await db
      .execute('ALTER TABLE qsm_starting_stock ADD COLUMN last_sync_at TEXT');
  await db.execute('ALTER TABLE qsm_starting_stock ADD COLUMN feed_error TEXT');
  await createStoreOutgoingOperations(db);
  await db.execute('''
    CREATE TABLE qsm_shared_payments (
      id TEXT PRIMARY KEY NOT NULL,
      store_id TEXT NOT NULL,
      position INTEGER NOT NULL CHECK(position > 0),
      operation_id TEXT NOT NULL,
      sale_id TEXT,
      reference TEXT NOT NULL,
      actor TEXT NOT NULL,
      method TEXT NOT NULL,
      amount_minor INTEGER NOT NULL CHECK(amount_minor > 0),
      accepted_at TEXT NOT NULL
    )
  ''');
  await db.execute('''
    CREATE INDEX qsm_shared_payments_position ON qsm_shared_payments(store_id, position)
  ''');
}

Future<void> createStoreOutgoingOperations(DatabaseExecutor db,
    {bool purchases = false,
    bool customers = false,
    bool transfers = false,
    bool adjustments = false,
    bool deliveries = false,
    bool consignment = false}) async {
  final kinds = [
    "'RECEIPT','SALE','PAYMENT'",
    if (purchases) "'PURCHASE_ORDER','PURCHASE_RECEIPT'",
    if (customers) "'CUSTOMER','CREDIT_PAYMENT'",
    if (transfers) "'TRANSFER'",
    if (adjustments) "'ADJUSTMENT'",
    if (deliveries) "'DELIVERY'",
    if (consignment) "'CONSIGNMENT'",
  ].join(',');
  await db.execute('''
    CREATE TABLE qsm_outgoing_operations (
      id TEXT PRIMARY KEY NOT NULL,
      store_id TEXT NOT NULL,
      server_login TEXT NOT NULL,
      kind TEXT NOT NULL CHECK(kind IN ($kinds)),
      reference TEXT NOT NULL,
      actor_user_id TEXT,
      payload TEXT NOT NULL,
      created_at TEXT NOT NULL,
      state TEXT NOT NULL CHECK(state IN ('PENDING','SYNCED','REVIEW')),
      server_position INTEGER CHECK(server_position > 0),
      review_reason TEXT,
      ${purchases ? 'evidence TEXT,' : ''}
      CHECK((state = 'SYNCED') = (server_position IS NOT NULL)),
      CHECK((state = 'REVIEW') = (review_reason IS NOT NULL)),
      UNIQUE(store_id, server_position)
    )
  ''');
  await db.execute('''
    CREATE INDEX qsm_outgoing_by_state ON qsm_outgoing_operations(store_id, state)
  ''');
}

Future<void> expandStoreOutgoingOperations(DatabaseExecutor db,
    {bool customers = false,
    bool transfers = false,
    bool adjustments = false,
    bool deliveries = false,
    bool consignment = false}) async {
  await db.execute('''
    ALTER TABLE qsm_outgoing_operations RENAME TO qsm_outgoing_operations_old
  ''');
  await db.execute('DROP INDEX qsm_outgoing_by_state');
  await createStoreOutgoingOperations(db,
      purchases: true,
      customers: customers,
      transfers: transfers,
      adjustments: adjustments,
      deliveries: deliveries,
      consignment: consignment);
  const columns = '''
    rowid, id, store_id, server_login, kind, reference, actor_user_id, payload,
    created_at, state, server_position, review_reason, evidence
  ''';
  await db.execute('''
    INSERT INTO qsm_outgoing_operations ($columns)
    SELECT $columns FROM qsm_outgoing_operations_old ORDER BY rowid
  ''');
  await db.execute('DROP TABLE qsm_outgoing_operations_old');
}

Future<void> migrateStoreTransfers(DatabaseExecutor db) =>
    expandStoreOutgoingOperations(db, customers: true, transfers: true);

Future<void> migrateStoreAdjustments(DatabaseExecutor db) =>
    expandStoreOutgoingOperations(db,
        customers: true, transfers: true, adjustments: true);

Future<void> migrateStoreDeliveries(DatabaseExecutor db) async {
  await expandStoreOutgoingOperations(db,
      customers: true, transfers: true, adjustments: true, deliveries: true);
  await db.execute('''
    ALTER TABLE sales_documents ADD COLUMN origin TEXT NOT NULL DEFAULT 'LOCAL'
    CHECK(origin IN ('LOCAL','STORE'))
  ''');
  await db.insert(
      'qsm_role_permissions',
      {
        'role_id': 'CASHIER',
        'permission_code': 'deliveries.manage',
      },
      conflictAlgorithm: ConflictAlgorithm.ignore);
}
