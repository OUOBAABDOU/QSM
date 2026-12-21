import 'dart:convert';

import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import 'mobile_store_ledger.dart';
import 'mobile_store_protocol.dart';
import 'operation_transaction.dart';
import 'security_repository.dart';
import 'shared_credit_ledger.dart';
import 'shared_credit_migration.dart';
import 'shared_purchase_operations.dart';
import 'store_device_repository.dart';
import 'store_sync_access.dart';

class MobileStoreAccess {
  static const permission = 'settings.manage';
  static const _roles = {'OWNER', 'CASHIER', 'STOCK_KEEPER'};
  static const denied = MobileStoreError(403, 'STORE_OPERATION_DENIED',
      'Ce compte ne peut pas effectuer cette action.');
  static const unauthenticated = MobileStoreError(
      401,
      'DEVICE_SYNC_ACCESS_REQUIRED',
      'Reconnecte l’appareil avec le compte du magasin.');

  static Future<MobileRow?> profile(DatabaseExecutor db) async =>
      (await db.query('qsm_mobile_host', where: 'singleton = 1')).singleOrNull;

  static Future<MobileActor> owner(Transaction txn, QsmSession session) async {
    await session.check(permission, executor: txn);
    final actor = await _user(txn, id: session.userId);
    if (actor?.role != 'OWNER') {
      throw StateError(
          'Le compte propriétaire doit configurer le téléphone hôte.');
    }
    return actor!;
  }

  static Future<MobileRow> configure(QsmSession session,
      {required String name,
      required String address,
      required String fingerprint}) async {
    final db = session.repository.db;
    final (configured, link, access) = await db.transaction((txn) async {
      final admin = await owner(txn, session);
      var host = await profile(txn);
      if (host == null) {
        final source = await txn.query('qsm_starting_stock', limit: 1);
        final linked = await txn.query('qsm_store_devices',
            where: 'device_id = ?', whereArgs: [session.deviceId], limit: 1);
        if (source.isNotEmpty || linked.isNotEmpty) {
          throw StateError(
              'Cette installation utilise déjà un magasin associé. Choisis une installation locale indépendante pour créer le magasin du téléphone.');
        }
        final nameValue = mobileText({'name': name}, 'name', 100);
        host = {
          'singleton': 1,
          'store_id': const Uuid().v4(),
          'name': nameValue,
          'device_id': session.deviceId,
          'fingerprint': fingerprint,
          'created_at': utcNow(),
        };
        await MobileStoreLedger.open(txn);
        await txn.insert('qsm_mobile_host', host);
        if (await hasSharedCredit(txn)) await seedHostCredits(txn);
        await txn.insert('qsm_mobile_devices', {
          'id': session.deviceId,
          'user_id': admin.id,
          'name': 'Téléphone hôte',
          'paired_at': utcNow(),
        });
        await txn.insert('qsm_starting_stock', {
          'singleton': 1,
          'store_id': host['store_id'],
          'captured_at': host['created_at'],
          'feed_position': 0,
        });
        await session.audit(
            txn, 'MOBILE_STORE_CREATED', 'store', host['store_id'] as String);
      } else if (host['device_id'] != session.deviceId ||
          host['fingerprint'] != fingerprint) {
        throw StateError(
            'Identité du magasin différente. Rapproche la sauvegarde avant de transférer le téléphone hôte.');
      }
      final device = await deviceView(txn, host, admin, session.deviceId);
      final row = {
        ...device,
        'address': address,
        'verified_at': utcNow(),
        'tls_fingerprint': fingerprint,
      };
      await txn.insert('qsm_store_devices', row,
          conflictAlgorithm: ConflictAlgorithm.replace);
      final access = await token(txn, admin, deviceId: session.deviceId);
      return (host, StoreDeviceLink(row), access);
    });
    await StoreSyncAccess.save(
        link, access['token'] as String, access['expires_at'] as String);
    return configured;
  }

  static Future<void> postPurchase(
      Transaction txn, QsmSession session, MobileRow operation) async {
    await session.check('purchases.manage', executor: txn);
    if (!isPurchaseOperation(operation['kind'])) throw invalidMobileRequest;
    await _postLocal(txn, session, operation);
  }

  static Future<MobileRow> postCredit(
      Transaction txn, QsmSession session, MobileRow operation) async {
    await session.check('cash.manage', executor: txn);
    if (operation['kind'] == 'SALE' && operation['credit'] != null) {
      await session.check('sales.create', executor: txn);
      await session.check('sales.credit', executor: txn);
    } else if (operation['kind'] != creditPaymentOperation) {
      throw invalidMobileRequest;
    }
    return _postLocal(txn, session, operation);
  }

  static Future<MobileRow> _postLocal(
      Transaction txn, QsmSession session, MobileRow operation) async {
    final host = await profile(txn);
    final actor = await _user(txn, id: session.userId, allowManager: true);
    if (host == null ||
        host['device_id'] != session.deviceId ||
        actor == null) {
      throw StateError('Vérifie l’identité du magasin et le compte QSM.');
    }
    await MobileStoreLedger.verifyProjection(txn, host);
    return MobileStoreLedger.accept(txn, session.deviceId, actor,
        {'store_id': host['store_id'], ...operation});
  }

  static Future<MobileActor?> _user(DatabaseExecutor db,
      {String? id, String? login, bool allowManager = false}) async {
    final rows = await db.rawQuery('''
      SELECT u.id, u.username, u.display_name, r.role_id
      FROM qsm_users u JOIN qsm_user_roles r ON r.user_id = u.id
      WHERE u.is_active = 1 AND u.offline_allowed = 1
        AND ${id != null ? 'u.id = ?' : 'u.username = ? COLLATE NOCASE'}
    ''', [id ?? login]);
    final row = rows
        .where((row) =>
            _roles.contains(row['role_id']) ||
            allowManager && row['role_id'] == 'MANAGER')
        .singleOrNull;
    if (row == null) return null;
    return (
      id: row['id'] as String,
      login: row['username'] as String,
      name: row['display_name'] as String,
      role: row['role_id'] as String,
    );
  }

  static Future<void> require(
      DatabaseExecutor db, MobileActor actor, String permission) async {
    final row = await db.query('qsm_role_permissions',
        columns: ['permission_code'],
        where: 'role_id = ? AND permission_code = ?',
        whereArgs: [actor.role, permission],
        limit: 1);
    if (row.isEmpty) throw denied;
  }

  static Future<List<String>> employees(QsmSession session) =>
      session.repository.db.transaction((txn) async {
        await owner(txn, session);
        final accounts = await txn.rawQuery('''
          SELECT DISTINCT u.username FROM qsm_users u JOIN qsm_user_roles r ON r.user_id = u.id
          WHERE u.is_active = 1 AND u.offline_allowed = 1
          AND r.role_id IN ('CASHIER', 'STOCK_KEEPER') ORDER BY u.username
        ''');
        return [for (final row in accounts) row['username'] as String];
      });

  static const _pairingNotFound = MobileStoreError(
      404,
      'PAIRING_CODE_NOT_FOUND',
      'Ce code d’association est invalide ou a expiré.');

  static Future<MobileRow> pair(Transaction txn, MobileRow body) async {
    final login = mobileText(body, 'login', 120);
    final code = mobileText(body, 'code', 100);
    final device = body['device'];
    final deviceName = device is String && device.trim().isNotEmpty
        ? mobileText(body, 'device', 100)
        : 'Appareil';
    final peer = body['device_id'];
    final deviceId = peer is String && peer.isNotEmpty
        ? mobileText(body, 'device_id', 64)
        : '';
    final actor = await _user(txn, login: login);
    final digest = sha256Text(code);
    final invitation = actor == null
        ? null
        : (await txn.query('qsm_mobile_invitations',
                where: 'digest = ? AND user_id = ? AND expires_at > ?',
                whereArgs: [digest, actor.id, utcNow()]))
            .singleOrNull;
    if (actor == null || invitation == null) throw _pairingNotFound;
    final requests = await txn.query('qsm_mobile_join_requests',
        where: 'digest = ? AND user_id = ? AND device_id = ?',
        whereArgs: [digest, actor.id, deviceId]);
    final request = requests.singleOrNull;
    if (request != null) {
      final token = request['token'] as String?;
      final tokenExpiry = request['token_expires_at'] as String?;
      if (token != null &&
          tokenExpiry != null &&
          DateTime.parse(tokenExpiry).isAfter(DateTime.now())) {
        return {'access_token': token, 'expires_at': tokenExpiry};
      }
      if (token == null &&
          DateTime.parse(request['expires_at'] as String)
              .isAfter(DateTime.now())) {
        return {'pending': true};
      }
      throw _pairingNotFound;
    }
    final now = DateTime.now().toUtc();
    await txn.insert('qsm_mobile_join_requests', {
      'id': const Uuid().v4(),
      'digest': digest,
      'user_id': actor.id,
      'device_id': deviceId,
      'device_name': deviceName,
      'expires_at': invitation['expires_at'],
      'created_at': now.toIso8601String(),
    });
    await appendAudit(txn,
        action: 'MOBILE_JOIN_REQUESTED',
        entity: 'user',
        id: actor.id,
        details: {'device': deviceName});
    return {'pending': true};
  }

  static Future<List<MobileRow>> joinRequests(QsmSession session) =>
      session.repository.db.transaction((txn) async {
        await owner(txn, session);
        return txn.rawQuery('''
          SELECT r.id, r.device_id, r.device_name, r.created_at, u.username, u.display_name
          FROM qsm_mobile_join_requests r JOIN qsm_users u ON u.id = r.user_id
          WHERE r.token IS NULL AND r.expires_at > ?
          ORDER BY r.created_at
        ''', [utcNow()]);
      });

  static Future<void> approveJoin(QsmSession session, String requestId) =>
      session.repository.db.transaction((txn) async {
        await owner(txn, session);
        final request = (await txn.query('qsm_mobile_join_requests',
                where: 'id = ? AND token IS NULL AND expires_at > ?',
                whereArgs: [requestId, utcNow()]))
            .singleOrNull;
        if (request == null) {
          throw StateError('Cette demande a expiré ou est déjà traitée.');
        }
        final actor = await _user(txn, id: request['user_id'] as String);
        if (actor == null) {
          throw StateError('Le compte de cette demande est introuvable.');
        }
        final result = await token(txn, actor);
        await txn.update(
            'qsm_mobile_join_requests',
            {
              'token': result['token'],
              'token_expires_at': result['expires_at'],
            },
            where: 'id = ?',
            whereArgs: [requestId]);
        await appendAudit(txn,
            action: 'MOBILE_JOIN_APPROVED',
            entity: 'device_join',
            id: requestId,
            actorId: session.userId,
            details: {'login': actor.login});
      });

  static Future<void> denyJoin(QsmSession session, String requestId) =>
      session.repository.db.transaction((txn) async {
        await owner(txn, session);
        final updated = await txn.update(
            'qsm_mobile_join_requests', {'expires_at': utcNow()},
            where: 'id = ? AND token IS NULL AND expires_at > ?',
            whereArgs: [requestId, utcNow()]);
        if (updated != 1) {
          throw StateError('Cette demande a expiré ou est déjà traitée.');
        }
        await appendAudit(txn,
            action: 'MOBILE_JOIN_DENIED',
            entity: 'device_join',
            id: requestId,
            actorId: session.userId);
      });

  static Future<MobileRow> login(
      SecurityRepository security, MobileRow body) async {
    final username = mobileText(body, 'login', 120);
    final password = body['password'];
    if (password is! String ||
        password.isEmpty ||
        utf8.encode(password).length > 72) {
      throw unauthenticated;
    }
    final session =
        await security.login(username, password, platform: 'android');
    if (session == null) throw unauthenticated;
    try {
      return await security.db.transaction((txn) async {
        final actor = await _user(txn, id: session.userId);
        if (actor == null) throw unauthenticated;
        final result = await token(txn, actor);
        return {
          'access_token': result['token'],
          'expires_at': result['expires_at']
        };
      });
    } finally {
      await security.logout(session);
    }
  }

  static Future<MobileRow> token(Transaction txn, MobileActor actor,
      {String? deviceId}) async {
    final raw = mobileSecret();
    final expiry = DateTime.now()
        .toUtc()
        .add(deviceId == null
            ? const Duration(hours: 1)
            : const Duration(days: 30))
        .toIso8601String();
    await txn.delete('qsm_mobile_tokens',
        where: 'expires_at <= ?', whereArgs: [utcNow()]);
    if (deviceId != null) {
      await txn.delete('qsm_mobile_tokens',
          where: 'device_id = ?', whereArgs: [deviceId]);
    }
    await txn.insert('qsm_mobile_tokens', {
      'digest': sha256Text(raw),
      'user_id': actor.id,
      'device_id': deviceId,
      'expires_at': expiry,
    });
    return {'token': raw, 'expires_at': expiry};
  }

  static Future<MobileActor> authenticate(
      Transaction txn, String raw, String? deviceId,
      {required bool synchronization}) async {
    final tokens = await txn.query('qsm_mobile_tokens',
        where: 'digest = ? AND expires_at > ?',
        whereArgs: [sha256Text(raw), utcNow()]);
    final stored = tokens.singleOrNull;
    if (stored == null ||
        stored['device_id'] != (synchronization ? deviceId : null)) {
      throw unauthenticated;
    }
    final actor = await _user(txn, id: stored['user_id'] as String);
    if (actor == null) throw unauthenticated;
    if (deviceId != null) await _device(txn, actor, deviceId);
    return actor;
  }

  static Future<MobileRow> invite(
      Transaction txn, MobileActor owner, String login) async {
    if (owner.role != 'OWNER') throw denied;
    final invited = await _user(txn, login: login);
    if (invited == null || invited.role == 'OWNER') {
      throw const MobileStoreError(404, 'INVITED_ACCOUNT',
          'Choisis un compte actif de magasinier ou de caissier.');
    }
    final code = mobileSecret();
    final expires = DateTime.now()
        .toUtc()
        .add(const Duration(minutes: 15))
        .toIso8601String();
    await txn.delete('qsm_mobile_invitations',
        where: 'expires_at <= ?', whereArgs: [utcNow()]);
    await txn.insert('qsm_mobile_invitations', {
      'digest': sha256Text(code),
      'user_id': invited.id,
      'expires_at': expires,
    });
    await appendAudit(txn,
        action: 'MOBILE_INVITATION_ISSUED',
        entity: 'user',
        id: invited.id,
        actorId: owner.id);
    return {'code': code, 'expires_at': expires, 'login': invited.login};
  }

  static Future<MobileRow> associate(Transaction txn, MobileRow host,
      MobileActor actor, MobileRow body) async {
    if (body['expected_store_id'] != host['store_id']) {
      throw const MobileStoreError(
          409, 'OTHER_STORE', 'L’invitation correspond à un autre magasin.');
    }
    final code = mobileText(body, 'code', 100);
    final deviceId = mobileText(body, 'device_id', 64);
    final name = mobileText(body, 'name', 100);
    final hash = sha256Text(code);
    final invitation = (await txn.query('qsm_mobile_invitations',
            where: 'digest = ? AND user_id = ? AND expires_at > ?',
            whereArgs: [hash, actor.id, utcNow()]))
        .singleOrNull;
    if (invitation == null ||
        invitation['device_id'] != null &&
            invitation['device_id'] != deviceId) {
      throw const MobileStoreError(409, 'PAIRING_CODE',
          'Le code est expiré ou déjà utilisé. Demande une nouvelle invitation.');
    }
    final previous = (await txn.query('qsm_mobile_devices',
            where: 'id = ?', whereArgs: [deviceId]))
        .singleOrNull;
    if (deviceId == host['device_id'] ||
        previous != null && previous['user_id'] != actor.id) {
      throw denied;
    }
    if (invitation['device_id'] == null) {
      if (previous == null) {
        await txn.insert('qsm_mobile_devices', {
          'id': deviceId,
          'user_id': actor.id,
          'name': name,
          'paired_at': utcNow(),
        });
      } else {
        await txn.update('qsm_mobile_devices', {'name': name},
            where: 'id = ?', whereArgs: [deviceId]);
      }
      await txn.update('qsm_mobile_invitations', {'device_id': deviceId},
          where: 'digest = ?', whereArgs: [hash]);
      await appendAudit(txn,
          action: 'MOBILE_DEVICE_PAIRED',
          entity: 'device',
          id: deviceId,
          actorId: actor.id,
          deviceId: deviceId);
    }
    return deviceView(txn, host, actor, deviceId);
  }

  static Future<MobileRow> _device(
      Transaction txn, MobileActor actor, String id) async {
    final device = (await txn.query('qsm_mobile_devices',
            where: 'id = ? AND user_id = ?', whereArgs: [id, actor.id]))
        .singleOrNull;
    if (device == null) throw denied;
    return device;
  }

  static Future<MobileRow> deviceView(
      Transaction txn, MobileRow host, MobileActor actor, String id) async {
    final device = await _device(txn, actor, id);
    return {
      'device_id': id,
      'name': device['name'],
      'paired_at': device['paired_at'],
      'store_id': host['store_id'],
      'store_name': host['name'],
      'login': actor.login,
      'role': actor.role,
    };
  }
}
