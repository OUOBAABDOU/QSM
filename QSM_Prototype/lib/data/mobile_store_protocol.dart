import 'dart:convert';
import 'dart:math';

import 'store_offline_stock.dart';

typedef MobileRow = Map<String, Object?>;
typedef MobileActor = ({String id, String login, String name, String role});

class MobileStoreError implements Exception {
  const MobileStoreError(this.status, this.code, this.message);

  final int status;
  final String code, message;

  @override
  String toString() => message;
}

const invalidMobileRequest = MobileStoreError(
  422,
  'INVALID_REQUEST',
  'Les données de cette demande sont invalides.',
);

const maxMobileMicros = 999999999999999999;
const maxMobileMinor = 9000000000000000;

MobileRow mobileObject(Object? value) {
  if (value is! MobileRow) throw invalidMobileRequest;
  return value;
}

List<MobileRow> mobileRows(Object? value, int max) {
  if (value is! List || value.length > max) throw invalidMobileRequest;
  return value.map(mobileObject).toList();
}

String mobileText(MobileRow row, String key, int max) {
  final value = row[key];
  if (value is! String ||
      value.trim().isEmpty ||
      value.length > max ||
      value.contains('\u0000')) {
    throw invalidMobileRequest;
  }
  return value.trim();
}

int mobileMicros(Object? value) {
  final micros = StoreOfflineStock.parseMicros(value);
  if (micros == null) {
    throw const MobileStoreError(422, 'QUANTITY_OUT_OF_RANGE',
        'La quantité doit avoir au plus six décimales.');
  }
  return micros;
}

String? mobileStockQuantity(double quantity) {
  if (!quantity.isFinite || quantity == 0 || quantity.abs() >= 1e12) {
    return null;
  }
  final shortest = quantity.toString();
  if (StoreOfflineStock.parseMicros(shortest) != null) return shortest;
  final rounded = quantity.toStringAsFixed(6);
  final parsed = double.parse(rounded);
  // Allow floating-point noise from conversions and stock allocations.
  if (parsed == 0 ||
      (parsed - quantity).abs() > min(1e-8, quantity.abs() * 1e-12)) {
    return null;
  }
  return rounded;
}

String mobileQuantity(int micros) {
  final amount = micros.abs();
  return '${micros < 0 ? '-' : ''}${amount ~/ 1000000}.'
      '${(amount % 1000000).toString().padLeft(6, '0')}';
}

Object? _orderedJson(Object? value) {
  if (value is MobileRow) {
    final keys = value.keys.toList()..sort();
    return {for (final key in keys) key: _orderedJson(value[key])};
  }
  if (value is List) return value.map(_orderedJson).toList();
  return value;
}

String mobileCanonicalJson(Object value) => jsonEncode(_orderedJson(value));

String mobileSecret() {
  final secure = Random.secure();
  return base64Url
      .encode(List.generate(32, (_) => secure.nextInt(256)))
      .replaceAll('=', '');
}
