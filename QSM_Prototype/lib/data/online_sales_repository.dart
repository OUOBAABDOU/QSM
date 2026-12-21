import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../core/network/qsm_api_client.dart';

typedef OnlineCash = ({String registerId, String name, String? sessionId});
typedef OnlineProduct = ({
  String id,
  String code,
  String name,
  String unit,
  int unitPriceMinor,
});
typedef OnlineDraft = ({String id, int version, int totalMinor});
typedef OnlineReceipt = ({String id, int totalMinor, int changeMinor});
typedef OnlineStockLocation = ({String id, String name});
typedef OnlineStockRow = ({
  String productId,
  String sku,
  String name,
  String unit,
  String locationId,
  String locationName,
  String quantity,
});
typedef OnlineStockPage = ({
  List<OnlineStockLocation> locations,
  List<OnlineStockRow> items,
  bool hasMore,
});

class PendingOnlineSale {
  const PendingOnlineSale({
    required this.saleId,
    required this.version,
    required this.receivedMinor,
    required this.key,
  });

  factory PendingOnlineSale.fromJson(Map<String, Object?> data) =>
      PendingOnlineSale(
        saleId: data['sale_id'] as String,
        version: data['expected_version'] as int,
        receivedMinor: data['received_minor'] as int,
        key: data['key'] as String,
      );

  final String saleId;
  final int version;
  final int receivedMinor;
  final String key;

  Map<String, Object?> get request => {
        'expected_version': version,
        'received_minor': receivedMinor,
      };

  Map<String, Object?> toJson() => {'sale_id': saleId, 'key': key, ...request};
}

class PendingStockReceipt {
  const PendingStockReceipt({
    required this.locationId,
    required this.productId,
    required this.quantity,
    required this.reason,
    required this.key,
  });

  factory PendingStockReceipt.fromJson(Map<String, Object?> data) =>
      PendingStockReceipt(
        locationId: data['location_id'] as String,
        productId: data['product_id'] as String,
        quantity: data['quantity'] as String,
        reason: data['reason'] as String,
        key: data['key'] as String,
      );

  final String locationId;
  final String productId;
  final String quantity;
  final String reason;
  final String key;

  Map<String, Object?> get request => {
        'location_id': locationId,
        'product_id': productId,
        'kind': 'RECEIPT',
        'quantity': quantity,
        'reason': reason,
      };

  Map<String, Object?> toJson() => {'key': key, ...request};
}

class OnlineSalesRepository {
  OnlineSalesRepository(
    this.api, {
    Future<Directory> Function()? stateDirectory,
  }) : _stateDirectory = stateDirectory ?? getApplicationSupportDirectory;

  final QsmApiClient api;
  final Future<Directory> Function() _stateDirectory;
  String? _token;
  String? _login;
  String? _role;

  bool get canSell => _role == 'OWNER' || _role == 'CASHIER';
  bool get canReceive => _role == 'OWNER' || _role == 'STOCK_KEEPER';

  static Map<String, Object?> _object(Object? value) =>
      value as Map<String, Object?>;

  Future<String> signIn(String login, String password) async {
    final normalized = login.trim().toLowerCase();
    final data = _object(
      await api.send(
        'POST',
        '/auth/login',
        body: {'login': normalized, 'password': password},
      ),
    );
    _login = normalized;
    _token = data['access_token'] as String;
    _role = data['role'] as String;
    return data['display_name'] as String;
  }

  Future<String> signInPairing(String code) async {
    final data = _object(
      await api.send('POST', '/auth/pairing', body: {'code': code}),
    );
    _login = data['login'] as String;
    _token = data['access_token'] as String;
    _role = data['role'] as String;
    return data['display_name'] as String;
  }

  Future<void> signOut() async {
    final token = _token;
    _token = null;
    _login = null;
    _role = null;
    if (token != null) {
      await api.send('POST', '/auth/logout', token: token);
    }
  }

  Future<OnlineCash> cash() async {
    final registers = await api.send('GET', '/cash-registers', token: _token)
        as List<Object?>;
    if (registers.isEmpty) {
      throw const QsmApiException(
        'NO_REGISTER',
        'Aucune caisse en ligne disponible.',
      );
    }
    final register = _object(registers.first);
    final registerId = register['id'] as String;
    final sessions =
        await api.send('GET', '/cash-sessions', token: _token) as List<Object?>;
    final session = sessions
        .map(_object)
        .where((item) => item['register_id'] == registerId)
        .firstOrNull;
    return (
      registerId: registerId,
      name: register['name'] as String,
      sessionId: session?['id'] as String?,
    );
  }

  Future<OnlineCash> openCash(OnlineCash cash, int openingMinor) async {
    final data = _object(
      await api.send(
        'POST',
        '/cash-sessions',
        token: _token,
        body: {'register_id': cash.registerId, 'opening_minor': openingMinor},
      ),
    );
    return (
      registerId: cash.registerId,
      name: cash.name,
      sessionId: data['id'] as String,
    );
  }

  Future<OnlineProduct> product(String code) async {
    final data = _object(
      await api.send('GET', '/products', query: {'code': code}, token: _token),
    );
    return (
      id: data['id'] as String,
      code: data['code'] as String,
      name: data['name'] as String,
      unit: data['unit'] as String,
      unitPriceMinor: data['unit_price_minor'] as int,
    );
  }

  Future<OnlineDraft> prepareSale(
    String cashSessionId,
    Iterable<({OnlineProduct product, int quantity})> items,
  ) async {
    final created = _object(
      await api.send(
        'POST',
        '/sales',
        token: _token,
        body: {'cash_session_id': cashSessionId},
      ),
    );
    final id = created['id'] as String;
    final data = _object(
      await api.send(
        'PUT',
        '/sales/$id/lines',
        token: _token,
        body: {
          'expected_version': created['version'],
          'lines': [
            for (final item in items)
              {
                'product_id': item.product.id,
                'code': item.product.code,
                'quantity': item.quantity,
              },
          ],
        },
      ),
    );
    return (
      id: id,
      version: data['version'] as int,
      totalMinor: data['total_minor'] as int,
    );
  }

  Future<OnlineStockPage> stockLevels({
    String? locationId,
    String query = '',
    int offset = 0,
  }) async {
    final result = _object(
      await api.send(
        'GET',
        '/stock/levels',
        token: _token,
        query: {
          if (locationId != null) 'location_id': locationId,
          if (query.isNotEmpty) 'q': query,
          if (offset > 0) 'offset': offset.toString(),
        },
      ),
    );
    return (
      locations: [
        for (final item in (result['locations'] as List<Object?>).map(_object))
          (id: item['id'] as String, name: item['name'] as String),
      ],
      items: [
        for (final item in (result['items'] as List<Object?>).map(_object))
          (
            productId: item['product_id'] as String,
            sku: item['sku'] as String,
            name: item['name'] as String,
            unit: item['stock_unit'] as String,
            locationId: item['location_id'] as String,
            locationName: item['location_name'] as String,
            quantity: item['on_hand_qty'] as String,
          ),
      ],
      hasMore: result['has_more'] as bool,
    );
  }

  Future<File> _pendingFile(String kind) async {
    final login = _login;
    if (login == null) {
      throw const QsmApiException(
        'SESSION_REQUIRED',
        'Connecte-toi au serveur QSM.',
      );
    }
    final directory = await _stateDirectory();
    final scope = sha256.convert(utf8.encode('${api.baseUri.origin}\n$login'));
    return File(
      '${directory.path}${Platform.pathSeparator}qsm-$kind-$scope.json',
    );
  }

  Future<Map<String, Object?>?> _readPending(File file) async {
    if (!await file.exists()) return null;
    return _object(jsonDecode(await file.readAsString()));
  }

  Future<void> _savePending(
    String kind,
    Map<String, Object?> data,
    QsmApiException conflict,
  ) async {
    final file = await _pendingFile(kind);
    if (await file.exists()) throw conflict;
    await file.parent.create(recursive: true);
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(jsonEncode(data), flush: true);
    await temporary.rename(file.path);
  }

  Future<void> _deletePending(File file) async {
    if (await file.exists()) await file.delete();
  }

  Future<PendingOnlineSale?> pendingSale() async {
    final data = await _readPending(await _pendingFile('sale'));
    return data == null ? null : PendingOnlineSale.fromJson(data);
  }

  Future<PendingOnlineSale> saveConfirmation(
    OnlineDraft draft,
    int receivedMinor,
  ) async {
    final attempt = PendingOnlineSale(
      saleId: draft.id,
      version: draft.version,
      receivedMinor: receivedMinor,
      key: const Uuid().v4(),
    );
    await _savePending(
      'sale',
      attempt.toJson(),
      const QsmApiException(
        'SALE_PENDING',
        'Vérifie la vente en attente avant une nouvelle vente.',
      ),
    );
    return attempt;
  }

  Future<OnlineReceipt> confirm(PendingOnlineSale attempt) async {
    final persisted = await pendingSale();
    if (persisted == null ||
        persisted.key != attempt.key ||
        persisted.saleId != attempt.saleId) {
      throw const QsmApiException(
        'SALE_PENDING',
        'Vente en attente introuvable.',
      );
    }
    final data = _object(
      await api.send(
        'POST',
        '/sales/${persisted.saleId}/confirm',
        token: _token,
        idempotencyKey: persisted.key,
        body: persisted.request,
      ),
    );
    final payment = _object(data['payment']);
    final receipt = (
      id: data['id'] as String,
      totalMinor: data['total_minor'] as int,
      changeMinor: payment['change_minor'] as int,
    );
    await discardPending();
    return receipt;
  }

  Future<void> discardPending() async =>
      _deletePending(await _pendingFile('sale'));

  Future<PendingStockReceipt?> pendingStockReceipt() async {
    final data = await _readPending(await _pendingFile('stock-receipt'));
    return data == null ? null : PendingStockReceipt.fromJson(data);
  }

  Future<PendingStockReceipt> saveStockReceipt(
    OnlineStockRow row, {
    required String quantity,
    required String reason,
  }) async {
    final attempt = PendingStockReceipt(
      locationId: row.locationId,
      productId: row.productId,
      quantity: quantity,
      reason: reason,
      key: const Uuid().v4(),
    );
    await _savePending(
      'stock-receipt',
      attempt.toJson(),
      const QsmApiException(
        'RECEIPT_PENDING',
        'Vérifie la réception en attente avant d’en enregistrer une autre.',
      ),
    );
    return attempt;
  }

  Future<void> confirmStockReceipt(PendingStockReceipt attempt) async {
    final token = _token;
    final file = await _pendingFile('stock-receipt');
    final data = await _readPending(file);
    final persisted = data == null ? null : PendingStockReceipt.fromJson(data);
    if (persisted == null || persisted.key != attempt.key) {
      throw const QsmApiException(
        'RECEIPT_PENDING',
        'Réception en attente introuvable.',
      );
    }
    try {
      final result = _object(
        await api.send(
          'POST',
          '/stock/adjustments',
          token: token,
          idempotencyKey: persisted.key,
          body: persisted.request,
        ),
      );
      if (result['operation_id'] is! String ||
          result['location_id'] != persisted.locationId ||
          result['product_id'] != persisted.productId) {
        throw const QsmApiException(
            'RESPONSE', 'Confirmation de réception illisible.');
      }
    } on QsmApiException catch (error) {
      const rejected = {
        'INVALID_ADJUSTMENT',
        'INVALID_REQUEST',
        'LOCATION_NOT_FOUND',
        'PRODUCT_NOT_FOUND',
        'QUANTITY_OUT_OF_RANGE',
      };
      if (rejected.contains(error.code)) await _deletePending(file);
      rethrow;
    }
    await _deletePending(file);
  }

  void close() => api.close();
}
