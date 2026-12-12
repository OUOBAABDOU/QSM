import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core/network/mobile_store_invitation.dart';
import 'mobile_store_access.dart';
import 'mobile_store_api.dart';
import 'security_repository.dart';

typedef MobileHostState = ({
  String name,
  String ssid,
  String password,
  String address,
  String storeId,
  String fingerprint,
});

class MobileStoreHost {
  MobileStoreHost._() {
    if (Platform.isAndroid) {
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'stopped') {
          _generation++;
          await _close();
        }
      });
    }
  }

  static final instance = MobileStoreHost._();
  static const _channel = MethodChannel('qsm/mobile_host');
  static const _port = 8647;
  final state = ValueNotifier<MobileHostState?>(null);
  final _servers = <HttpServer>[];
  MobileStoreApi? _api;
  Future<void>? _drain;
  var _starting = false;
  var _stopping = false;
  var _generation = 0;

  Future<void> start(QsmSession session, String name) async {
    if (!Platform.isAndroid) {
      throw StateError('Le téléphone hôte utilise Android.');
    }
    if (_starting || _stopping) {
      throw StateError('Le point d’accès change déjà d’état.');
    }
    if (state.value != null) return;
    _starting = true;
    final generation = ++_generation;
    try {
      await session.repository.db.transaction((txn) async {
        await MobileStoreAccess.owner(txn, session);
        final profile = await MobileStoreAccess.profile(txn);
        if (profile == null &&
            (await txn.query('qsm_starting_stock', limit: 1)).isNotEmpty) {
          throw StateError(
              'Choisis une base locale indépendante pour créer le magasin du téléphone.');
        }
      });
      final identity =
          await _channel.invokeMapMethod<String, Uint8List>('identity');
      final certificate = identity?['certificate'];
      final key = identity?['key'];
      if (certificate == null || key == null) {
        throw StateError('Identité sécurisée indisponible.');
      }
      final fingerprint = sha256.convert(certificate).toString();
      final tls = SecurityContext()
        ..useCertificateChainBytes(
            utf8.encode(_pem('CERTIFICATE', certificate)))
        ..usePrivateKeyBytes(utf8.encode(_pem('PRIVATE KEY', key)));
      final hotspot = await _channel.invokeMapMethod<String, String>('start');
      final ip = InternetAddress.tryParse(hotspot?['address'] ?? '');
      if (ip == null ||
          ip.type != InternetAddressType.IPv4 ||
          ip.isLoopback ||
          hotspot?['ssid'] == null ||
          hotspot?['password'] == null) {
        throw StateError('L’adresse du réseau local est indisponible.');
      }
      if (generation != _generation) {
        throw StateError('Le point d’accès a été arrêté.');
      }
      final address = 'https://${ip.address}:$_port';
      final loopback = 'https://127.0.0.1:$_port';
      final external = await HttpServer.bindSecure(ip, _port, tls);
      _servers.add(external);
      final local =
          await HttpServer.bindSecure(InternetAddress.loopbackIPv4, _port, tls);
      _servers.add(local);
      final profile = await MobileStoreAccess.configure(session,
          name: name, address: loopback, fingerprint: fingerprint);
      if (generation != _generation) {
        throw StateError('Le point d’accès a été arrêté.');
      }
      final api = MobileStoreApi(session.repository.db);
      _api = api;
      for (final server in _servers) {
        server.idleTimeout = const Duration(seconds: 12);
        server.listen(api.handle);
      }
      state.value = (
        name: profile['name'] as String,
        ssid: hotspot!['ssid']!,
        password: hotspot['password']!,
        address: address,
        storeId: profile['store_id'] as String,
        fingerprint: fingerprint,
      );
    } catch (_) {
      await stop();
      rethrow;
    } finally {
      _starting = false;
    }
  }

  Future<({MobileStoreInvitation invitation, DateTime expiry})> invite(
      QsmSession session, String login) async {
    final local = state.value;
    if (local == null) throw StateError('Démarre le point d’accès du magasin.');
    return session.repository.db.transaction((txn) async {
      final owner = await MobileStoreAccess.owner(txn, session);
      final issued = await MobileStoreAccess.invite(txn, owner, login);
      return (
        invitation: MobileStoreInvitation(
          address: local.address,
          fingerprint: local.fingerprint,
          storeId: local.storeId,
          login: issued['login'] as String,
          code: issued['code'] as String,
        ),
        expiry: DateTime.parse(issued['expires_at'] as String),
      );
    });
  }

  Future<void> stop() async {
    if (_stopping) {
      await _drain;
      return;
    }
    final wasActive = _starting || _servers.isNotEmpty || state.value != null;
    _stopping = true;
    _generation++;
    try {
      await _close();
      if (Platform.isAndroid && wasActive) {
        await _channel.invokeMethod<void>('stop');
      }
    } finally {
      _stopping = false;
    }
  }

  Future<void> _close() async {
    final draining = _drain;
    if (draining != null) return draining;
    final api = _api;
    _api = null;
    final idle = api?.stopAccepting();
    final closing = _servers.toList();
    _servers.clear();
    state.value = null;
    final done = Future.wait<void>([
      for (final server in closing) server.close(force: true).then((_) {}),
      if (idle != null) idle,
    ]).then((_) {});
    _drain = done;
    try {
      await done;
    } finally {
      _drain = null;
    }
  }

  static String _pem(String type, List<int> bytes) {
    final encoded = base64Encode(bytes);
    final lines = [
      for (var i = 0; i < encoded.length; i += 64)
        encoded.substring(i, i + 64 < encoded.length ? i + 64 : encoded.length),
    ];
    return '-----BEGIN $type-----\n${lines.join('\n')}\n-----END $type-----\n';
  }
}
