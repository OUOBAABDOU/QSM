import 'package:sqflite/sqflite.dart';

import '../core/network/mobile_store_invitation.dart';
import '../core/network/qsm_api_client.dart';
import 'operation_transaction.dart';
import 'security_repository.dart';
import 'store_starting_stock.dart';

typedef StoreAccess = ({String address, String login, String password});

class StoreDeviceLink {
  StoreDeviceLink(Map<String, Object?> data)
      : deviceId = data['device_id'] as String,
        storeId = data['store_id'] as String,
        storeName = data['store_name'] as String,
        name = data['name'] as String,
        login = data['login'] as String,
        role = data['role'] as String,
        address = data['address'] as String,
        fingerprint = data['tls_fingerprint'] as String?,
        verifiedAt = DateTime.parse(data['verified_at'] as String);

  final String deviceId, storeId, storeName, name, login, role, address;
  final String? fingerprint;
  final DateTime verifiedAt;
}

typedef StoreDeviceState = ({
  StoreDeviceLink? link,
  DateTime? stockDate,
  int? position
});

class StoreDeviceRepository {
  StoreDeviceRepository(this.session);

  static const permission = 'settings.manage';
  final QsmSession session;
  Database get _db => session.repository.db;
  String get _devicePath => '/devices/${session.deviceId}';

  Future<StoreDeviceState> state() async {
    await session.check(permission);
    final link = await _link(_db);
    final source = await _source(_db);
    return (
      link: link,
      stockDate: source == null
          ? null
          : DateTime.parse(source['captured_at'] as String),
      position: source?['feed_position'] as int?,
    );
  }

  Future<({String code, DateTime expiresAt})> issueCode(
    StoreAccess access,
    String account,
  ) async {
    await session.check(permission);
    return withStoreAuthentication(access, (api, token) async {
      final response = storeObject(await api.send(
        'POST',
        '/devices/pairing-codes',
        token: token,
        body: {'login': account},
      ));
      return (
        code: response['code'] as String,
        expiresAt: DateTime.parse(response['expires_at'] as String),
      );
    });
  }

  Future<void> associate(
    StoreAccess access, {
    required String name,
    required String code,
    MobileStoreInvitation? invitation,
  }) async {
    await session.check(permission);
    final currentStore = await _expectedStore(_db);
    final currentLink = await _link(_db);
    if (invitation != null &&
        (currentStore != null && currentStore != invitation.storeId ||
            currentLink?.fingerprint != null &&
                currentLink!.fingerprint != invitation.fingerprint ||
            access.address != invitation.address ||
            access.login != invitation.login ||
            code != invitation.code)) {
      throw StateError(
          'Cette invitation ne correspond pas à l’identité du magasin associé.');
    }
    if (invitation == null && currentLink?.fingerprint != null) {
      throw StateError(
          'Scanne une invitation du téléphone hôte pour conserver son identité.');
    }
    final expected = invitation?.storeId ?? currentStore;
    await withStoreAuthentication(access, (api, token) async {
      final response = storeObject(await api.send(
        'POST',
        '/devices/associate',
        token: token,
        body: {
          'device_id': session.deviceId,
          'name': name,
          'code': code,
          if (expected != null) 'expected_store_id': expected,
        },
      ));
      if (expected != null && response['store_id'] != expected) {
        throw StateError('Le serveur a renvoyé un autre magasin.');
      }
      await _recordLink(response, api.baseUri.origin, invitation?.fingerprint);
    }, fingerprint: invitation?.fingerprint);
  }

  Future<void> verifyAddress(StoreAccess access) async {
    await session.check(permission);
    final link = await _link(_db);
    if (link == null) {
      throw StateError('Associe d’abord cet appareil au magasin.');
    }
    await withStoreAuthentication(access, (api, token) async {
      final response =
          storeObject(await api.send('GET', _devicePath, token: token));
      await _recordLink(response, api.baseUri.origin, link.fingerprint);
    }, fingerprint: link.fingerprint);
  }

  Future<StoreStartingStock> startingStock(String password) async {
    await session.check(permission);
    final link = await _link(_db);
    if (link == null) {
      throw StateError('Associe d’abord cet appareil au magasin.');
    }
    final access =
        (address: link.address, login: link.login, password: password);
    return withStoreAuthentication(access, (api, token) async {
      final data = storeObject(await api.send(
        'GET',
        '$_devicePath/starting-stock',
        token: token,
      ));
      final stock = StoreStartingStock(data);
      if (stock.storeId != link.storeId || stock.deviceId != session.deviceId) {
        throw StateError('Cette adresse ne correspond pas au magasin associé.');
      }
      return stock;
    }, fingerprint: link.fingerprint);
  }

  Future<bool> importStartingStock(StoreStartingStock stock) =>
      _db.transaction((txn) async {
        await session.check(permission, executor: txn);
        final link = await _link(txn);
        if (link?.storeId != stock.storeId ||
            stock.deviceId != session.deviceId) {
          throw StateError(
              'Le stock de départ ne correspond pas à cet appareil.');
        }
        final current = await _source(txn);
        if (current != null) {
          if (current['store_id'] != stock.storeId) {
            throw StateError(
                'Cette base contient déjà le stock de départ d’un autre magasin.');
          }
          if (current['feed_position'] != null) return false;
          final queued = await txn.query('qsm_outgoing_operations',
              columns: ['id'],
              where: 'store_id = ?',
              whereArgs: [stock.storeId],
              limit: 1);
          if (queued.isNotEmpty) {
            throw StateError(
                'Des opérations locales sont en attente. Le responsable doit les rapprocher avant d’initialiser la synchronisation.');
          }
          await stock.apply(txn, verifyOnly: true);
          await txn.update(
              'qsm_starting_stock', {'feed_position': stock.position},
              where: 'singleton = 1');
          await session.audit(
              txn, 'STORE_STARTING_STOCK_RECONCILED', 'store', stock.storeId,
              details: {'position': stock.position});
          return true;
        }
        await stock.apply(txn);
        final capturedAt = stock.capturedAt.toIso8601String();
        await txn.insert('qsm_starting_stock', {
          'singleton': 1,
          'store_id': stock.storeId,
          'captured_at': capturedAt,
          'feed_position': stock.position,
        });
        await session.audit(
            txn, 'STORE_STARTING_STOCK_IMPORTED', 'store', stock.storeId,
            details: {
              'captured_at': capturedAt,
              'products': stock.productCount
            });
        return true;
      });

  Future<StoreDeviceLink?> _link(DatabaseExecutor executor) async {
    final rows = await executor.query('qsm_store_devices',
        where: 'device_id = ?', whereArgs: [session.deviceId], limit: 1);
    return rows.isEmpty ? null : StoreDeviceLink(rows.single);
  }

  Future<Map<String, Object?>?> _source(DatabaseExecutor executor) async =>
      (await executor.query('qsm_starting_stock',
              where: 'singleton = 1', limit: 1))
          .singleOrNull;

  Future<String?> _expectedStore(DatabaseExecutor executor) async =>
      (await _source(executor))?['store_id'] as String? ??
      (await _link(executor))?.storeId;

  Future<void> _recordLink(Map<String, Object?> response, String address,
      String? fingerprint) async {
    final row = {
      for (final column in [
        'device_id',
        'name',
        'store_id',
        'store_name',
        'login',
        'role',
        'paired_at',
      ])
        column: response[column] as String,
      'address': address,
      if (fingerprint != null) 'tls_fingerprint': fingerprint,
      'verified_at': utcNow(),
    };
    final link = StoreDeviceLink(row);
    if (link.deviceId != session.deviceId) {
      throw StateError(
          'Le serveur a renvoyé un identifiant d’appareil différent.');
    }
    await _db.transaction((txn) async {
      await session.check(permission, executor: txn);
      final expected = await _expectedStore(txn);
      if (expected != null && expected != link.storeId) {
        throw StateError('Cette adresse correspond à un autre magasin.');
      }
      await txn.insert('qsm_store_devices', row,
          conflictAlgorithm: ConflictAlgorithm.replace);
      await session.audit(
          txn, 'STORE_DEVICE_VERIFIED', 'store_device', link.deviceId,
          details: {'store_id': link.storeId, 'server_role': link.role});
    });
  }
}

Future<T> withStoreAuthentication<T>(
  StoreAccess access,
  Future<T> Function(QsmApiClient api, String token) operation, {
  String? fingerprint,
}) async {
  final api = QsmApiClient(access.address, fingerprint: fingerprint);
  String? token;
  try {
    final response = storeObject(await api.send(
      'POST',
      '/auth/login',
      body: {'login': access.login, 'password': access.password},
    ));
    token = response['access_token'] as String;
    return await operation(api, token);
  } on TypeError {
    throw const QsmApiException(
      'STORE_RESPONSE',
      'Les données de ce serveur QSM sont incompatibles.',
    );
  } finally {
    try {
      if (token != null) await api.send('POST', '/auth/logout', token: token);
    } on QsmApiException {
      // The short-lived server session expires even if the network drops.
    } finally {
      api.close();
    }
  }
}

Map<String, Object?> storeObject(Object? response) {
  if (response is Map<String, Object?>) return response;
  throw const QsmApiException(
      'STORE_RESPONSE', 'Réponse du serveur QSM illisible.');
}
