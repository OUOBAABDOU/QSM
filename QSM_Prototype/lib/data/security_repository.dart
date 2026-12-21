import 'dart:convert';
import 'dart:isolate';
import 'dart:math';

import 'package:bcrypt/bcrypt.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import 'operation_transaction.dart';

const _auditFields = [
  'id',
  'actor_user_id',
  'device_id',
  'action',
  'entity_type',
  'entity_id',
  'details_json',
  'ip_address',
  'created_at',
  'previous_hash',
];

String _auditHash(Map<String, Object?> event) => sha256Text(
    jsonEncode({for (final field in _auditFields) field: event[field]}));

class QsmSession {
  QsmSession._(this.repository, this.userId, this.displayName, this.deviceId,
      this._token, this.expiresAt, Set<String> permissions)
      : permissions = Set.unmodifiable(permissions);

  final SecurityRepository repository;
  final String userId, displayName, deviceId, _token;
  final DateTime expiresAt;
  final Set<String> permissions;

  bool can(String permission) => permissions.contains(permission);

  Future<void> check(String permission, {DatabaseExecutor? executor}) =>
      repository.require(this, permission, executor: executor);

  Future<void> audit(
    DatabaseExecutor executor,
    String action,
    String entity,
    String? id, {
    Map<String, Object?> details = const {},
  }) =>
      appendAudit(executor,
          action: action,
          entity: entity,
          id: id,
          actorId: userId,
          deviceId: deviceId,
          details: details);
}

Future<void> appendAudit(
  DatabaseExecutor executor, {
  required String action,
  required String entity,
  String? id,
  String? actorId,
  String? deviceId,
  Map<String, Object?> details = const {},
}) async {
  final previous = await executor.query('qsm_audit_log',
      columns: ['event_hash'], orderBy: 'rowid DESC', limit: 1);
  final event = <String, Object?>{
    'id': const Uuid().v4(),
    'actor_user_id': actorId,
    'device_id': deviceId,
    'action': action,
    'entity_type': entity,
    'entity_id': id,
    'details_json': jsonEncode(details),
    'ip_address': null,
    'created_at': utcNow(),
    'previous_hash': previous.isEmpty ? null : previous.single['event_hash'],
  };
  await executor
      .insert('qsm_audit_log', {...event, 'event_hash': _auditHash(event)});
}

class SecurityRepository {
  SecurityRepository(this.db);
  final Database db;
  final _uuid = const Uuid();

  Future<bool> setupRequired() async =>
      (await db.query('qsm_users', columns: ['id'], limit: 1)).isEmpty;

  Future<String> _passwordHash(String password) async {
    if (password.length < 10 || utf8.encode(password).length > 72) {
      throw ArgumentError(
          'Choisir un mot de passe d’au moins 10 caractères et d’au plus 72 octets UTF-8.');
    }
    return Isolate.run(
        () => BCrypt.hashpw(password, BCrypt.gensalt(logRounds: 12)));
  }

  Future<void> createOwner(
      {required String username,
      required String displayName,
      required String password}) async {
    final hash = await _passwordHash(password);
    await db.transaction((txn) async {
      if ((await txn.query('qsm_users', columns: ['id'], limit: 1))
          .isNotEmpty) {
        throw StateError('Le compte propriétaire a déjà été configuré.');
      }
      final id =
          await _createAccount(txn, username, displayName, hash, 'OWNER');
      await appendAudit(txn,
          action: 'OWNER_CREATED', entity: 'user', id: id, actorId: id);
    });
  }

  Future<String> _createAccount(Transaction txn, String username,
      String displayName, String hash, String role) async {
    if (username.trim().isEmpty || displayName.trim().isEmpty) {
      throw ArgumentError('Identifiant et nom obligatoires.');
    }
    final id = _uuid.v4();
    final now = utcNow();
    await txn.insert('qsm_users', {
      'id': id,
      'username': username.trim(),
      'display_name': displayName.trim(),
      'password_hash': hash,
      'created_at': now,
      'updated_at': now,
    });
    await txn.insert('qsm_user_roles', {'role_id': role, 'user_id': id});
    return id;
  }

  Future<String> installDeviceId(String platform) =>
      db.transaction((txn) => _device(txn, platform));

  Future<QsmSession> provisionStoreDevice({
    required String username,
    required String displayName,
    required String role,
    required String password,
    required String platform,
  }) async {
    if (role != 'CASHIER' && role != 'STOCK_KEEPER') {
      throw ArgumentError(
          'Seuls les comptes caissier et magasinier rejoignent un appareil.');
    }
    final hash = await _passwordHash(password);
    await db.transaction((txn) async {
      if ((await txn.query('qsm_users',
              columns: ['id'],
              where: 'username = ? COLLATE NOCASE',
              whereArgs: [username.trim()]))
          .isNotEmpty) {
        throw StateError('Un compte local utilise déjà cet identifiant.');
      }
      final id = await _createAccount(txn, username, displayName, hash, role);
      await appendAudit(txn,
          action: 'STORE_DEVICE_PROVISIONED', entity: 'user', id: id);
    });
    final session = await login(username, password, platform: platform);
    if (session == null) {
      throw StateError('La session de l’appareil n’a pas pu être ouverte.');
    }
    return session;
  }

  Future<void> createEmployee(
    QsmSession actor, {
    required String username,
    required String displayName,
    required String password,
    required String role,
  }) async {
    await actor.check('users.manage');
    if (role == 'OWNER')
      throw ArgumentError('Le rôle propriétaire est réservé.');
    final hash = await _passwordHash(password);
    await db.transaction((txn) async {
      await actor.check('users.manage', executor: txn);
      final rolePermissions = await txn.query('qsm_role_permissions',
          columns: ['permission_code'],
          where: 'role_id = ?',
          whereArgs: [role]);
      final permissions = await _permissions(txn, actor.userId);
      if (!permissions.containsAll(
          rolePermissions.map((row) => row['permission_code'] as String))) {
        throw StateError(
            'Ce rôle contient des autorisations que vous ne pouvez pas déléguer.');
      }
      final id = await _createAccount(txn, username, displayName, hash, role);
      await actor
          .audit(txn, 'EMPLOYEE_CREATED', 'user', id, details: {'role': role});
    });
  }

  Future<void> setActive(QsmSession actor, String userId, bool active) async {
    await db.transaction((txn) async {
      await actor.check('users.manage', executor: txn);
      final roles = await txn
          .query('qsm_user_roles', where: 'user_id = ?', whereArgs: [userId]);
      if (actor.userId == userId ||
          roles.any((row) => row['role_id'] == 'OWNER')) {
        throw StateError('Ce compte ne peut pas être désactivé ici.');
      }
      final updated = await txn.update(
          'qsm_users', {'is_active': active ? 1 : 0, 'updated_at': utcNow()},
          where: 'id = ?', whereArgs: [userId]);
      if (updated != 1) throw StateError('Compte introuvable.');
      await txn.update('qsm_sessions', {'revoked_at': utcNow()},
          where: 'user_id = ? AND revoked_at IS NULL', whereArgs: [userId]);
      await actor.audit(txn, active ? 'EMPLOYEE_ENABLED' : 'EMPLOYEE_DISABLED',
          'user', userId);
    });
  }

  Future<void> setRolePermission(
      QsmSession actor, String role, String permission, bool enabled) async {
    if (role == 'OWNER')
      throw ArgumentError('Les permissions du propriétaire sont réservées.');
    await db.transaction((txn) async {
      await actor.check('roles.manage', executor: txn);
      if (enabled) {
        await actor.check(permission, executor: txn);
        await txn.insert('qsm_role_permissions',
            {'role_id': role, 'permission_code': permission},
            conflictAlgorithm: ConflictAlgorithm.ignore);
      } else {
        await txn.delete('qsm_role_permissions',
            where: 'role_id = ? AND permission_code = ?',
            whereArgs: [role, permission]);
      }
      await txn.update('qsm_sessions', {'revoked_at': utcNow()},
          where:
              'revoked_at IS NULL AND user_id IN (SELECT user_id FROM qsm_user_roles WHERE role_id = ?)',
          whereArgs: [role]);
      await actor.audit(txn, 'ROLE_PERMISSION_CHANGED', 'role', role,
          details: {'permission': permission, 'enabled': enabled});
    });
  }

  Future<QsmSession?> login(String username, String password,
      {required String platform}) async {
    final rows = await db.query('qsm_users',
        where: 'username = ? COLLATE NOCASE',
        whereArgs: [username.trim()],
        limit: 1);
    if (rows.isEmpty ||
        !_canSignIn(rows.single, DateTime.now().toUtc()) ||
        utf8.encode(password).length > 72) return null;
    final id = rows.single['id'] as String;
    final storedHash = rows.single['password_hash'] as String;
    final valid = await Isolate.run(() => BCrypt.checkpw(password, storedHash));
    return db.transaction((txn) async {
      final current =
          (await txn.query('qsm_users', where: 'id = ?', whereArgs: [id]))
              .single;
      final now = DateTime.now().toUtc();
      if (!_canSignIn(current, now) || current['password_hash'] != storedHash)
        return null;
      if (!valid) {
        final attempts = (current['failed_attempts'] as int) + 1;
        final locked = attempts >= 5;
        await txn.update(
            'qsm_users',
            {
              'failed_attempts': locked ? 0 : attempts,
              'locked_until': locked
                  ? now.add(const Duration(minutes: 15)).toIso8601String()
                  : null,
              'updated_at': now.toIso8601String(),
            },
            where: 'id = ?',
            whereArgs: [id]);
        if (locked)
          await appendAudit(txn,
              action: 'ACCOUNT_TEMPORARILY_LOCKED', entity: 'user', id: id);
        return null;
      }

      final device = await _device(txn, platform);
      final secure = Random.secure();
      final token =
          base64Url.encode(List.generate(32, (_) => secure.nextInt(256)));
      final sessionId = _uuid.v4();
      final expiry = now.add(const Duration(hours: 12));
      await txn.update(
          'qsm_users', {'failed_attempts': 0, 'locked_until': null},
          where: 'id = ?', whereArgs: [id]);
      await txn.insert('qsm_user_devices', {'user_id': id, 'device_id': device},
          conflictAlgorithm: ConflictAlgorithm.ignore);
      await txn.insert('qsm_sessions', {
        'id': sessionId,
        'user_id': id,
        'device_id': device,
        'token_hash': sha256Text(token),
        'auth_mode': 'local',
        'created_at': now.toIso8601String(),
        'expires_at': expiry.toIso8601String(),
      });
      final permissions = await _permissions(txn, id);
      await appendAudit(txn,
          action: 'LOGIN',
          entity: 'session',
          id: sessionId,
          actorId: id,
          deviceId: device);
      return QsmSession._(this, id, current['display_name'] as String, device,
          token, expiry, permissions);
    });
  }

  bool _canSignIn(Map<String, Object?> row, DateTime now) {
    final lockedUntil = row['locked_until'] as String?;
    return row['is_active'] == 1 &&
        row['offline_allowed'] == 1 &&
        (lockedUntil == null || !DateTime.parse(lockedUntil).isAfter(now));
  }

  Future<String> _device(Transaction txn, String platform) async {
    final items =
        await txn.query('qsm_settings', where: "key = 'install_device_id'");
    final id = items.isEmpty ? _uuid.v4() : items.single['value'] as String;
    if (items.isEmpty) {
      await txn
          .insert('qsm_settings', {'key': 'install_device_id', 'value': id});
      await txn.insert('qsm_devices', {
        'id': id,
        'label': 'Ce poste QSM',
        'platform': platform,
        'created_at': utcNow(),
      });
    }
    final updated = await txn.update('qsm_devices', {'last_seen_at': utcNow()},
        where: 'id = ? AND is_active = 1', whereArgs: [id]);
    if (updated != 1) throw StateError('Ce poste est désactivé.');
    return id;
  }

  Future<Set<String>> _permissions(
      DatabaseExecutor executor, String userId) async {
    final rows = await executor.rawQuery('''
      SELECT DISTINCT rp.permission_code FROM qsm_user_roles ur
      JOIN qsm_role_permissions rp ON rp.role_id = ur.role_id
      WHERE ur.user_id = ?
    ''', [userId]);
    return rows.map((row) => row['permission_code'] as String).toSet();
  }

  Future<void> require(QsmSession session, String permission,
      {DatabaseExecutor? executor}) async {
    final rows = await (executor ?? db).rawQuery('''
      SELECT 1 FROM qsm_sessions s
      JOIN qsm_users u ON u.id = s.user_id AND u.is_active = 1
      JOIN qsm_devices d ON d.id = s.device_id AND d.is_active = 1
      JOIN qsm_user_roles ur ON ur.user_id = s.user_id
      JOIN qsm_role_permissions rp ON rp.role_id = ur.role_id
      WHERE s.token_hash = ? AND s.user_id = ? AND s.revoked_at IS NULL
        AND s.expires_at > ? AND rp.permission_code = ? LIMIT 1
    ''', [sha256Text(session._token), session.userId, utcNow(), permission]);
    if (rows.isEmpty)
      throw StateError('Autorisation refusée ou session expirée.');
  }

  Future<void> logout(QsmSession session) async {
    await db.transaction((txn) async {
      final updated = await txn.update('qsm_sessions', {'revoked_at': utcNow()},
          where: 'token_hash = ? AND revoked_at IS NULL',
          whereArgs: [sha256Text(session._token)]);
      if (updated != 0) await session.audit(txn, 'LOGOUT', 'session', null);
    });
  }

  Future<List<Map<String, Object?>>> users(QsmSession actor) async {
    await actor.check('users.manage');
    return db.rawQuery('''
      SELECT u.id, u.username, u.display_name, u.is_active, r.label AS role, r.code AS role_code
      FROM qsm_users u JOIN qsm_user_roles ur ON ur.user_id = u.id
      JOIN qsm_roles r ON r.id = ur.role_id ORDER BY u.display_name
    ''');
  }

  Future<List<Map<String, Object?>>> auditLog(QsmSession actor) async {
    await actor.check('audit.read');
    return db.rawQuery('''
      SELECT a.*, u.display_name AS actor_name FROM qsm_audit_log a
      LEFT JOIN qsm_users u ON u.id = a.actor_user_id ORDER BY a.rowid DESC LIMIT 200
    ''');
  }

  Future<({int checked, String? invalidEvent})> verifyAudit(QsmSession actor) =>
      db.transaction((txn) async {
        await actor.check('audit.read', executor: txn);
        final events = await txn.query('qsm_audit_log', orderBy: 'rowid');
        String? previous;
        var checked = 0;
        for (final event in events) {
          final hash = event['event_hash'] as String;
          if (event['previous_hash'] != previous || hash != _auditHash(event)) {
            return (checked: checked, invalidEvent: event['id'] as String);
          }
          checked++;
          previous = hash;
        }
        return (checked: checked, invalidEvent: null);
      });
}
