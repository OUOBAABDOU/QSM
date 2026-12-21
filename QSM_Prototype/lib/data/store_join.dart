import 'dart:convert';
import 'dart:math';

import 'package:sqflite/sqflite.dart';

import '../core/network/mobile_store_invitation.dart';
import '../core/network/qsm_api_client.dart';
import 'app_database.dart';
import 'operation_transaction.dart';
import 'security_repository.dart';
import 'store_device_repository.dart';
import 'store_starting_stock.dart';
import 'store_sync_access.dart';

/// Rejoint le magasin d'un téléphone hôte en scannant son invitation QR :
/// la session de l'appareil est ouverte sans compte ni mot de passe à saisir.
Future<QsmSession> joinStoreByInvitation(
  MobileStoreInvitation invitation, {
  required String deviceName,
  required String platform,
}) async {
  final db = AppDatabase.instance.db;
  final security = SecurityRepository(db);
  final deviceId = await security.installDeviceId(platform);
  if ((await db.query('qsm_store_devices',
          columns: ['device_id'],
          where: 'device_id = ?',
          whereArgs: [deviceId]))
      .isNotEmpty) {
    throw StateError('Cet appareil est déjà associé à un magasin.');
  }
  final api =
      QsmApiClient(invitation.address, fingerprint: invitation.fingerprint);
  try {
    final accessToken = await _approvedToken(api, invitation,
        deviceId: deviceId, deviceName: deviceName);
    final linked = storeObject(
        await api.send('POST', '/devices/associate', token: accessToken, body: {
      'device_id': deviceId,
      'name': deviceName,
      'code': invitation.code,
      'expected_store_id': invitation.storeId,
    }));
    final link = StoreDeviceLink({
      ...linked,
      'address': api.baseUri.origin,
      'tls_fingerprint': invitation.fingerprint,
      'verified_at': utcNow(),
    });
    if (link.deviceId != deviceId || link.storeId != invitation.storeId) {
      throw StateError(
          'Le magasin joint ne correspond pas à l’invitation scannée.');
    }
    final role = link.role;
    if (role != 'CASHIER' && role != 'STOCK_KEEPER') {
      throw StateError(
          'Ce compte ne peut pas être associé à un appareil du magasin.');
    }
    final secure = Random.secure();
    final password =
        base64Url.encode(List.generate(24, (_) => secure.nextInt(256)));
    final session = await security.provisionStoreDevice(
      username: 'appareil-${link.login}',
      displayName: deviceName,
      role: role,
      password: password,
      platform: platform,
    );
    await db.transaction((txn) async {
      await txn.insert(
          'qsm_store_devices',
          {
            'device_id': link.deviceId,
            'name': link.name,
            'store_id': link.storeId,
            'store_name': link.storeName,
            'login': link.login,
            'role': link.role,
            'paired_at': linked['paired_at'],
            'address': link.address,
            'tls_fingerprint': link.fingerprint,
            'verified_at': link.verifiedAt.toIso8601String(),
          },
          conflictAlgorithm: ConflictAlgorithm.replace);
      await session.audit(
          txn, 'STORE_DEVICE_VERIFIED', 'store_device', link.deviceId,
          details: {'store_id': link.storeId, 'server_role': link.role});
    });

    final syncAccess = storeObject(await api.send(
        'POST', '/devices/${link.deviceId}/sync-access',
        token: accessToken, body: {'store_id': link.storeId}));
    final syncToken = syncAccess['token'] as String;
    await StoreSyncAccess.save(
        link, syncToken, syncAccess['expires_at'] as String);

    final snapshotData = storeObject(await api.send(
        'GET', '/devices/${link.deviceId}/starting-stock',
        token: accessToken, query: {'store_id': link.storeId}));
    final snapshot = StoreStartingStock(snapshotData);
    if (snapshot.storeId != link.storeId ||
        snapshot.deviceId != session.deviceId) {
      throw StateError('Le stock de départ ne correspond pas à cet appareil.');
    }
    await db.transaction((txn) async {
      final current = (await txn.query('qsm_starting_stock',
              columns: ['store_id', 'feed_position'], limit: 1))
          .singleOrNull;
      if (current == null) {
        await snapshot.apply(txn);
        await txn.insert('qsm_starting_stock', {
          'singleton': 1,
          'store_id': snapshot.storeId,
          'captured_at': snapshot.capturedAt.toIso8601String(),
          'feed_position': snapshot.position,
        });
      }
      await session.audit(
          txn, 'STORE_STARTING_STOCK_IMPORTED', 'store', snapshot.storeId,
          details: {'position': snapshot.position});
    });
    return session;
  } finally {
    api.close();
  }
}

/// Demande la session au téléphone hôte : la connexion reste en attente tant
/// que le propriétaire n’a pas approuvé l’appareil depuis son téléphone.
Future<String> _approvedToken(
  QsmApiClient api,
  MobileStoreInvitation invitation, {
  required String deviceId,
  required String deviceName,
}) async {
  final deadline = DateTime.now().add(const Duration(minutes: 3));
  while (true) {
    final response = storeObject(await api.send('POST', '/auth/pair', body: {
      'login': invitation.login,
      'code': invitation.code,
      'device_id': deviceId,
      'device': deviceName,
    }));
    final token = response['access_token'];
    if (token is String) return token;
    if (response['pending'] != true) {
      throw StateError('Réponse du téléphone hôte illisible.');
    }
    if (DateTime.now().isAfter(deadline)) {
      throw StateError('Le propriétaire n’a pas validé la connexion à temps.');
    }
    await Future<void>.delayed(const Duration(seconds: 5));
  }
}
