import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import 'mobile_store_access.dart';
import 'mobile_store_controls.dart';
import 'mobile_store_ledger.dart';
import 'mobile_store_protocol.dart';
import 'operation_transaction.dart';
import 'security_repository.dart';
import 'shared_credit_ledger.dart';
import 'shared_credit_migration.dart';
import 'shared_customers.dart';
import 'shared_purchase_operations.dart';
import 'shared_purchase_snapshot.dart';

class MobileStoreApi {
  MobileStoreApi(this.db);

  final Database db;
  static const _missing =
      MobileStoreError(404, 'ROUTE', 'Action du magasin introuvable.');
  static const _busy = MobileStoreError(
      503, 'BUSY', 'Le téléphone hôte reçoit trop de demandes.');
  static const _other = MobileStoreError(
      409, 'OTHER_STORE', 'Cet appareil est associé à un autre magasin.');
  static const _maximumBody = 512 * 1024;
  static const _timeout = Duration(seconds: 10);
  int _open = 0;
  Completer<void>? _shutdown;
  final _logins = <String, ({DateTime start, int count})>{};

  Future<void> stopAccepting() {
    final shutdown = _shutdown ??= Completer<void>();
    if (_open == 0 && !shutdown.isCompleted) shutdown.complete();
    return shutdown.future;
  }

  Future<void> handle(HttpRequest request) async {
    final response = request.response;
    response.headers
      ..contentType = ContentType.json
      ..set(HttpHeaders.cacheControlHeader, 'no-store');
    final admitted = _shutdown == null && _open < 16;
    if (admitted) _open++;
    try {
      if (!admitted) throw _busy;
      final path = request.uri.pathSegments;
      if (path.length < 3 || path[0] != 'api' || path[1] != 'v1') {
        throw _missing;
      }
      final endpoint = '/${path.skip(2).join('/')}';
      final method = request.method;
      final body = {'PUT', 'POST'}.contains(method)
          ? await _body(request)
          : <String, Object?>{};
      final result = await dispatch(method, endpoint,
          query: request.uri.queryParameters,
          token: _bearer(request),
          key: request.headers.value('Idempotency-Key'),
          body: body,
          address: request.connectionInfo?.remoteAddress.address ?? '');
      response.write(jsonEncode(result));
    } on MobileStoreError catch (error) {
      _error(response, error);
    } on FormatException {
      _error(response, invalidMobileRequest);
    } on TimeoutException {
      _error(
          response,
          const MobileStoreError(
              408, 'REQUEST_TIMEOUT', 'Demande du magasin interrompue.'));
    } catch (error, stack) {
      if (kDebugMode) {
        debugPrint('Service local QSM : ${error.runtimeType}\n$stack');
      }
      _error(
          response,
          const MobileStoreError(500, 'MOBILE_STORE',
              'Le téléphone hôte doit vérifier ses données.'));
    } finally {
      if (admitted) {
        _open--;
        final shutdown = _shutdown;
        if (_open == 0 && shutdown != null && !shutdown.isCompleted) {
          shutdown.complete();
        }
      }
      try {
        await response.close();
      } on IOException {
        // The operation was committed independently of transport.
      }
    }
  }

  static void _error(HttpResponse response, MobileStoreError error) {
    response.statusCode = error.status;
    response.write(jsonEncode({
      'detail': {'code': error.code, 'message': error.message}
    }));
  }

  static String? _bearer(HttpRequest request) {
    final authorization =
        request.headers.value(HttpHeaders.authorizationHeader);
    if (authorization == null || !authorization.startsWith('Bearer ')) {
      return null;
    }
    final token = authorization.substring(7);
    return token.length == 43 ? token : null;
  }

  static Future<MobileRow> _body(HttpRequest request) async {
    if (request.contentLength > _maximumBody) throw invalidMobileRequest;
    final bytes = <int>[];
    await for (final chunk in request.timeout(_timeout)) {
      if (bytes.length + chunk.length > _maximumBody) {
        throw invalidMobileRequest;
      }
      bytes.addAll(chunk);
    }
    return bytes.isEmpty ? {} : mobileObject(jsonDecode(utf8.decode(bytes)));
  }

  Future<Object?> dispatch(
    String method,
    String endpoint, {
    Map<String, String> query = const {},
    MobileRow body = const {},
    String? token,
    String? key,
    String address = '',
  }) async {
    if (method == 'GET' && endpoint == '/health') {
      if (await MobileStoreAccess.profile(db) == null) throw _busy;
      return {'status': 'ok'};
    }
    if (method == 'POST' &&
        (endpoint == '/auth/login' || endpoint == '/auth/pair')) {
      if (await MobileStoreAccess.profile(db) == null) throw _busy;
      final now = DateTime.now();
      _logins.removeWhere((_, window) =>
          now.difference(window.start) >= const Duration(seconds: 15));
      final previous = _logins[address];
      if ((previous?.count ?? 0) >= 8 ||
          previous == null && _logins.length >= 100) {
        throw const MobileStoreError(429, 'AUTH_RATE',
            'Attends un instant avant de réessayer la connexion.');
      }
      _logins[address] =
          (start: previous?.start ?? now, count: (previous?.count ?? 0) + 1);
      if (endpoint == '/auth/pair') {
        return db.transaction((txn) => MobileStoreAccess.pair(txn, body));
      }
      return MobileStoreAccess.login(SecurityRepository(db), body);
    }
    if (token == null) throw MobileStoreAccess.unauthenticated;

    return db.transaction((txn) async {
      final host = await MobileStoreAccess.profile(txn);
      if (host == null) throw _busy;
      if (endpoint.startsWith('/devices/') &&
          !{'/devices/associate', '/devices/pairing-codes'}
              .contains(endpoint)) {
        final parts = endpoint.split('/');
        final device = parts[2];
        final action = parts.skip(3).join('/');
        final sync = {
          'operations',
          'changes',
          'catalogue',
          'purchases',
          'customers',
          'offline-stock',
          'conflicts/exchange'
        }.contains(action);
        final actor = await MobileStoreAccess.authenticate(txn, token, device,
            synchronization: sync);
        if (sync) await MobileStoreAccess.require(txn, actor, 'stock.read');
        if (sync || action == 'sync-access') {
          if ((method == 'GET' ? query['store_id'] : body['store_id']) !=
              host['store_id']) {
            throw _other;
          }
        }
        switch ((method, action)) {
          case ('GET', ''):
            return MobileStoreAccess.deviceView(txn, host, actor, device);
          case ('GET', 'starting-stock'):
            await MobileStoreAccess.require(txn, actor, 'stock.read');
            await MobileStoreLedger.verifyProjection(txn, host);
            final view =
                await MobileStoreAccess.deviceView(txn, host, actor, device);
            return MobileStoreLedger.snapshot(txn, view);
          case ('POST', 'sync-access'):
            return MobileStoreAccess.token(txn, actor, deviceId: device);
          case ('GET', 'catalogue'):
            return {
              ...await MobileStoreLedger.catalogue(txn),
              'purchase_sync': true,
              'customer_sync': await hasSharedCredit(txn),
            };
          case ('GET', 'customers'):
            await MobileStoreAccess.require(txn, actor, 'customers.manage');
            if (!await hasSharedCredit(txn)) throw _missing;
            final through = int.tryParse(query['through'] ?? '');
            if (through == null || through < 0) throw invalidMobileRequest;
            if (through < await MobileStoreLedger.position(txn)) return {};
            return SharedCustomers.snapshot(txn, query['known']);
          case ('GET', 'purchases'):
            await MobileStoreAccess.require(txn, actor, 'purchases.manage');
            final through = int.tryParse(query['through'] ?? '');
            final after = int.tryParse(query['after'] ?? '');
            if (through == null ||
                through < 0 ||
                query.containsKey('after') &&
                    (after == null || after < 0 || after > through)) {
              throw invalidMobileRequest;
            }
            return SharedPurchaseSnapshot.read(txn, through, after);
          case ('GET', 'changes'):
            await MobileStoreLedger.verifyProjection(txn, host);
            final after = int.tryParse(query['after'] ?? '');
            final limit = int.tryParse(query['limit'] ?? '');
            if (after == null || limit == null) throw invalidMobileRequest;
            return MobileStoreLedger.changes(txn, actor, after, limit);
          case ('POST', 'operations'):
            await MobileStoreLedger.verifyProjection(txn, host);
            if (body['kind'] == 'SALE' && body['credit'] != null) {
              await MobileStoreAccess.require(txn, actor, 'cash.manage');
            }
            await MobileStoreAccess.require(
                txn,
                actor,
                switch (body['kind']) {
                  'SALE' => 'sales.create',
                  'PAYMENT' || creditPaymentOperation => 'cash.manage',
                  customerOperation => 'customers.manage',
                  purchaseOrderOperation ||
                  purchaseReceiptOperation =>
                    'purchases.manage',
                  'DELIVERY' => 'deliveries.manage',
                  'CONSIGNMENT' =>
                    body['consignment_return'] is Map &&
                            (body['consignment_return'] as Map)['settlement'] == 'account'
                        ? 'sales.return'
                        : 'cash.manage',
                  _ => 'stock.adjust',
                });
            return MobileStoreLedger.accept(txn, device, actor, body);
          case ('PUT', 'offline-stock'):
            return MobileStoreControls.publishRegisters(
                txn, device, actor, body);
          case ('POST', 'conflicts/exchange'):
            return MobileStoreControls.exchange(txn, device, actor, body);
          default:
            throw _missing;
        }
      }

      final actor = await MobileStoreAccess.authenticate(txn, token, null,
          synchronization: false);
      switch ((method, endpoint)) {
        case ('POST', '/auth/logout'):
          await txn.delete('qsm_mobile_tokens',
              where: 'digest = ?', whereArgs: [sha256Text(token)]);
          return {'status': 'ok'};
        case ('POST', '/devices/associate'):
          return MobileStoreAccess.associate(txn, host, actor, body);
        case ('POST', '/devices/pairing-codes'):
          return MobileStoreAccess.invite(
              txn, actor, mobileText(body, 'login', 120));
      }
      if (actor.role != 'OWNER') throw MobileStoreAccess.denied;
      switch ((method, endpoint)) {
        case ('GET', '/offline-stock'):
          await MobileStoreLedger.verifyProjection(txn, host);
          return MobileStoreControls.stock(txn);
        case ('POST', '/offline-stock/grants'):
          await MobileStoreLedger.verifyProjection(txn, host);
          return MobileStoreControls.grant(txn, actor, key, body);
        case ('GET', '/store-conflicts'):
          return MobileStoreControls.conflicts(txn);
      }
      if (method == 'POST' &&
          endpoint.startsWith('/store-conflicts/') &&
          endpoint.endsWith('/decision') &&
          endpoint.split('/').length == 4) {
        return MobileStoreControls.decide(
            txn, actor, endpoint.split('/')[2], body);
      }
      throw _missing;
    });
  }
}
