import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

class QsmApiException implements Exception {
  const QsmApiException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => message;
}

class QsmApiClient {
  QsmApiClient(String server, {String? fingerprint})
      : baseUri = _parseServer(server) {
    _http =
        fingerprint == null ? HttpClient() : _localClient(baseUri, fingerprint);
    _http.connectionTimeout = const Duration(seconds: 8);
  }

  final Uri baseUri;
  late final HttpClient _http;
  static const _timeout = Duration(seconds: 12);

  static Uri _parseServer(String server) {
    final uri = Uri.tryParse(server.trim());
    if (uri == null ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        (uri.hasPort && (uri.port < 1 || uri.port > 65535)) ||
        (uri.path.isNotEmpty && uri.path != '/') ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw const QsmApiException(
        'SERVER_URL',
        'Indique l’adresse du serveur QSM, sans chemin.',
      );
    }
    final localDebug =
        kDebugMode && uri.scheme == 'http' && _isLocalHost(uri.host);
    if (uri.scheme != 'https' && !localDebug) {
      throw const QsmApiException(
        'SERVER_URL',
        'Utilise HTTPS, ou une adresse IPv4 privée pour ce pilote de test.',
      );
    }
    return uri;
  }

  static bool _isLocalHost(String host) {
    if (host == 'localhost') return true;
    final address = InternetAddress.tryParse(host);
    if (address == null || address.type != InternetAddressType.IPv4) {
      return false;
    }
    final octets = address.rawAddress;
    return address.isLoopback ||
        octets[0] == 10 ||
        (octets[0] == 172 && octets[1] >= 16 && octets[1] <= 31) ||
        (octets[0] == 192 && octets[1] == 168);
  }

  static Uri localServer(String address, String fingerprint) {
    final uri = _parseServer(address);
    if (uri.scheme != 'https' ||
        InternetAddress.tryParse(uri.host) == null ||
        !_isLocalHost(uri.host) ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(fingerprint)) {
      throw const QsmApiException(
        'MOBILE_CERTIFICATE',
        'L’invitation du téléphone hôte contient une adresse ou une identité invalide.',
      );
    }
    return uri;
  }

  static HttpClient _localClient(Uri uri, String fingerprint) {
    localServer(uri.origin, fingerprint);
    return HttpClient(context: SecurityContext(withTrustedRoots: false))
      ..findProxy = ((_) => 'DIRECT')
      ..badCertificateCallback = (certificate, host, port) =>
          host == uri.host &&
          port == uri.port &&
          certificate.startValidity.isBefore(DateTime.now()) &&
          certificate.endValidity.isAfter(DateTime.now()) &&
          sha256.convert(certificate.der).toString() == fingerprint;
  }

  Future<Object?> send(
    String method,
    String path, {
    Map<String, String>? query,
    Map<String, Object?>? body,
    String? token,
    String? idempotencyKey,
  }) async {
    final uri = baseUri.replace(path: '/api/v1$path', queryParameters: query);
    HttpClientRequest? opened;
    try {
      final request = await _http.openUrl(method, uri).timeout(_timeout);
      opened = request;
      request.followRedirects = false;
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (token != null) {
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      }
      if (idempotencyKey != null) {
        request.headers.set('Idempotency-Key', idempotencyKey);
      }
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.write(jsonEncode(body));
      }
      final response = await request.close().timeout(_timeout);
      final source =
          await response.transform(utf8.decoder).join().timeout(_timeout);
      final success = response.statusCode >= 200 && response.statusCode < 300;
      Object? payload;
      if (source.isNotEmpty) {
        try {
          payload = jsonDecode(source);
        } on FormatException {
          if (success) rethrow;
        }
      }
      if (success) return payload;
      final detail = payload is Map ? payload['detail'] : null;
      if (detail is Map &&
          detail['code'] is String &&
          detail['message'] is String) {
        throw QsmApiException(
          detail['code'] as String,
          detail['message'] as String,
        );
      }
      throw QsmApiException(
        'HTTP_${response.statusCode}',
        'Le serveur a répondu avec une erreur (${response.statusCode}).',
      );
    } on TimeoutException {
      opened?.abort();
      throw const QsmApiException(
        'CONNECTION',
        'Le serveur tarde à répondre. Vérifie la connexion.',
      );
    } on IOException {
      throw const QsmApiException(
        'CONNECTION',
        'Impossible de joindre le serveur de vente QSM.',
      );
    } on FormatException {
      throw const QsmApiException(
        'RESPONSE',
        'Réponse du serveur de vente illisible.',
      );
    }
  }

  void close() => _http.close(force: true);
}
