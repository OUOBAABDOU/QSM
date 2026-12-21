import 'package:sqflite/sqflite.dart';

class SecurityMigration {
  static Future<void> up(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS qsm_users (
        id TEXT PRIMARY KEY,
        username TEXT NOT NULL UNIQUE COLLATE NOCASE,
        display_name TEXT NOT NULL,
        password_hash TEXT NOT NULL,
        is_active INTEGER NOT NULL DEFAULT 1,
        offline_allowed INTEGER NOT NULL DEFAULT 1,
        failed_attempts INTEGER NOT NULL DEFAULT 0,
        locked_until TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS qsm_roles (
        id TEXT PRIMARY KEY,
        code TEXT NOT NULL UNIQUE,
        label TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS qsm_permissions (
        code TEXT PRIMARY KEY,
        label TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS qsm_user_roles (
        user_id TEXT NOT NULL,
        role_id TEXT NOT NULL,
        PRIMARY KEY(user_id, role_id),
        FOREIGN KEY(user_id) REFERENCES qsm_users(id),
        FOREIGN KEY(role_id) REFERENCES qsm_roles(id)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS qsm_role_permissions (
        role_id TEXT NOT NULL,
        permission_code TEXT NOT NULL,
        PRIMARY KEY(role_id, permission_code),
        FOREIGN KEY(role_id) REFERENCES qsm_roles(id),
        FOREIGN KEY(permission_code) REFERENCES qsm_permissions(code)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS qsm_devices (
        id TEXT PRIMARY KEY,
        label TEXT NOT NULL,
        platform TEXT,
        is_active INTEGER NOT NULL DEFAULT 1,
        last_seen_at TEXT,
        created_at TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS qsm_user_devices (
        user_id TEXT NOT NULL,
        device_id TEXT NOT NULL,
        PRIMARY KEY(user_id, device_id),
        FOREIGN KEY(user_id) REFERENCES qsm_users(id),
        FOREIGN KEY(device_id) REFERENCES qsm_devices(id)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS qsm_sessions (
        id TEXT PRIMARY KEY,
        user_id TEXT NOT NULL,
        device_id TEXT NOT NULL,
        token_hash TEXT NOT NULL,
        ip_address TEXT,
        auth_mode TEXT NOT NULL,
        created_at TEXT NOT NULL,
        expires_at TEXT NOT NULL,
        revoked_at TEXT,
        FOREIGN KEY(user_id) REFERENCES qsm_users(id),
        FOREIGN KEY(device_id) REFERENCES qsm_devices(id)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS qsm_audit_log (
        id TEXT PRIMARY KEY,
        actor_user_id TEXT,
        device_id TEXT,
        action TEXT NOT NULL,
        entity_type TEXT,
        entity_id TEXT,
        details_json TEXT NOT NULL,
        ip_address TEXT,
        created_at TEXT NOT NULL,
        previous_hash TEXT,
        event_hash TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS qsm_audit_no_update
      BEFORE UPDATE ON qsm_audit_log
      BEGIN SELECT RAISE(ABORT, 'QSM audit log is append-only'); END
    ''');
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS qsm_audit_no_delete
      BEFORE DELETE ON qsm_audit_log
      BEGIN SELECT RAISE(ABORT, 'QSM audit log is append-only'); END
    ''');

    await _seedPermissions(db);
    await _seedRoles(db);
  }

  static Future<void> _seedPermissions(DatabaseExecutor db) async {
    const items = <String, String>{
      'dashboard.read': 'Consulter le tableau de bord',
      'products.read': 'Consulter les produits',
      'products.manage': 'Gérer les produits',
      'stock.read': 'Consulter le stock',
      'stock.adjust': 'Ajuster le stock',
      'sales.create': 'Créer les ventes',
      'sales.read': 'Consulter les ventes',
      'purchases.manage': 'Gérer les achats',
      'customers.manage': 'Gérer les clients',
      'suppliers.manage': 'Gérer les fournisseurs',
      'users.manage': 'Gérer les utilisateurs',
      'roles.manage': 'Gérer les rôles et permissions',
      'audit.read': 'Consulter le journal d’audit',
      'settings.manage': 'Gérer les paramètres',
      'sales.approve_discount': 'Autoriser les remises au-delà du seuil',
      'sales.credit': 'Autoriser une vente à crédit',
      'sales.return': 'Valider les retours clients',
      'cash.manage': 'Gérer les sessions et mouvements de caisse',
      'expenses.approve': 'Approuver ou refuser les dépenses',
      'deliveries.manage': 'Gérer les livraisons',
      'sites.manage': 'Gérer les chantiers',
      'contacts.manage': 'Gérer les contacts et comptes auxiliaires',
      'reports.read': 'Consulter les rapports',
      'reports.financial.read': 'Consulter les rapports financiers',
      'reports.export': 'Exporter les rapports',
    };
    for (final e in items.entries) {
      await db.insert('qsm_permissions', {'code': e.key, 'label': e.value},
          conflictAlgorithm: ConflictAlgorithm.ignore);
    }
  }

  static Future<void> _seedRoles(DatabaseExecutor db) async {
    const roles = <String, String>{
      'OWNER': 'Boss / Propriétaire',
      'MANAGER': 'Responsable',
      'CASHIER': 'Caissier',
      'STOCK_KEEPER': 'Magasinier',
      'COURIER': 'Livreur',
      'VIEWER': 'Consultation seule',
    };
    for (final e in roles.entries) {
      await db.insert(
          'qsm_roles', {'id': e.key, 'code': e.key, 'label': e.value},
          conflictAlgorithm: ConflictAlgorithm.ignore);
    }

    final permissions = await db.query('qsm_permissions');
    final all = permissions.map((p) => p['code'] as String).toList();
    final mapping = <String, List<String>>{
      'OWNER': all,
      'MANAGER': all
          .where((p) =>
              p != 'users.manage' &&
              p != 'roles.manage' &&
              p != 'settings.manage')
          .toList(),
      'CASHIER': [
        'dashboard.read',
        'products.read',
        'stock.read',
        'sales.create',
        'sales.read',
        'customers.manage',
        'sales.credit',
        'cash.manage',
        'deliveries.manage'
      ],
      'STOCK_KEEPER': [
        'dashboard.read',
        'products.read',
        'products.manage',
        'stock.read',
        'stock.adjust',
        'purchases.manage',
        'suppliers.manage'
      ],
      'COURIER': ['dashboard.read', 'sales.read', 'deliveries.manage'],
      'VIEWER': ['dashboard.read', 'products.read', 'stock.read', 'sales.read'],
    };
    for (final entry in mapping.entries) {
      for (final permission in entry.value) {
        await db.insert(
            'qsm_role_permissions',
            {
              'role_id': entry.key,
              'permission_code': permission,
            },
            conflictAlgorithm: ConflictAlgorithm.ignore);
      }
    }
  }
}
