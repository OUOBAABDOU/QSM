import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qsm/core/network/qsm_api_client.dart';
import 'package:qsm/data/money.dart';
import 'package:qsm/data/online_sales_repository.dart';

void main() {
  test('Le pilote de test accepte les IPv4 privées et exige HTTPS ailleurs',
      () {
    for (final host in [
      'localhost',
      '127.0.0.1',
      '10.0.2.2',
      '172.16.0.1',
      '172.31.0.1',
      '192.168.137.1',
    ]) {
      final client = QsmApiClient('http://$host:8000');
      addTearDown(client.close);
      expect(client.baseUri.origin, 'http://$host:8000');
    }
    for (final host in [
      '172.15.0.1',
      '172.32.0.1',
      '192.169.1.1',
      'qsm.example.com',
    ]) {
      expect(
        () => QsmApiClient('http://$host'),
        throwsA(isA<QsmApiException>()),
      );
    }
    final client = QsmApiClient('https://qsm.example.com');
    addTearDown(client.close);
    expect(client.baseUri.scheme, 'https');
  });

  test('Les montants saisis conservent les centièmes exacts', () {
    expect(parseMinorAmount('11 000,50'), isNull);
    expect(parseMinorAmount('11000,50'), 1100050);
    expect(parseMinorAmount('90071992547409,91'), 9007199254740991);
    expect(parseMinorAmount('90071992547409,92'), isNull);
  });

  test('La reprise après redémarrage renvoie la même confirmation', () async {
    final directory = await Directory.systemTemp.createTemp('qsm-online-test-');
    addTearDown(() => directory.delete(recursive: true));
    final firstApi = _SaleApi(responseLost: true);
    final first = OnlineSalesRepository(
      firstApi,
      stateDirectory: () async => directory,
    );
    addTearDown(first.close);
    await first.signIn('Propriétaire', 'mot-de-passe-test');
    final attempt = await first.saveConfirmation((
      id: 'vente-1',
      version: 2,
      totalMinor: 1100000,
    ), 1200000);
    await expectLater(first.confirm(attempt), throwsA(isA<QsmApiException>()));

    final retryApi = _SaleApi();
    final restarted = OnlineSalesRepository(
      retryApi,
      stateDirectory: () async => directory,
    );
    addTearDown(restarted.close);
    await restarted.signIn('propriétaire', 'mot-de-passe-test');
    final pending = (await restarted.pendingSale())!;
    expect(pending.key, attempt.key);
    expect(pending.request, attempt.request);
    expect(await restarted.confirm(pending), (
      id: 'vente-1',
      totalMinor: 1100000,
      changeMinor: 100000,
    ));
    expect(retryApi.key, firstApi.key);
    expect(await restarted.pendingSale(), isNull);
  });
}

class _SaleApi extends QsmApiClient {
  _SaleApi({this.responseLost = false}) : super('https://qsm.test');

  final bool responseLost;
  String? key;

  @override
  Future<Object?> send(
    String method,
    String path, {
    Map<String, String>? query,
    Map<String, Object?>? body,
    String? token,
    String? idempotencyKey,
  }) async {
    if (path == '/auth/login') {
      return {
        'access_token': 'jeton-test',
        'display_name': 'Propriétaire test',
        'role': 'OWNER',
      };
    }
    expect(path, '/sales/vente-1/confirm');
    expect(token, 'jeton-test');
    expect(body, {'expected_version': 2, 'received_minor': 1200000});
    key = idempotencyKey;
    if (responseLost) {
      throw const QsmApiException('CONNECTION', 'Réponse perdue');
    }
    return {
      'id': 'vente-1',
      'total_minor': 1100000,
      'payment': {'change_minor': 100000},
    };
  }
}
