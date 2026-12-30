import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:sqflite/sqflite.dart';

Future<T> inTransaction<T>(
  DatabaseExecutor executor,
  Future<T> Function(Transaction) operation,
) =>
    executor is Transaction
        ? operation(executor)
        : (executor as Database).transaction(operation);

String utcNow() => DateTime.now().toUtc().toIso8601String();

String sha256Text(String value) =>
    sha256.convert(utf8.encode(value)).toString();

Future<String> nextOperationNumber(
  Transaction txn, {
  required String prefix,
  required String table,
  required String column,
}) async {
  const allowedColumns = {
    'sales_documents': 'document_number',
    'purchase_orders': 'order_number',
    'purchase_receipts': 'receipt_number',
    'sale_returns': 'number',
  };
  if (allowedColumns[table] != column ||
      !RegExp(r'^[A-Z0-9]+$').hasMatch(prefix)) {
    throw ArgumentError('Format de numérotation invalide.');
  }
  final year = DateTime.now().year;
  final head = '$prefix-$year-';
  final rows = await txn.query(table,
      columns: [column], where: '$column LIKE ?', whereArgs: ['$head%']);
  var greatest = 0;
  final sequencePattern = RegExp('^${RegExp.escape(head)}([0-9]+)\$');
  for (final row in rows) {
    final value = row[column] as String?;
    final match = value == null ? null : sequencePattern.firstMatch(value);
    final sequence = int.tryParse(match?.group(1) ?? '');
    if (sequence != null && sequence > greatest) greatest = sequence;
  }
  var next = greatest + 1;
  while (true) {
    final candidate = '$head${next.toString().padLeft(6, '0')}';
    final exists = await txn.query(table,
        columns: [column],
        where: '$column = ?',
        whereArgs: [candidate],
        limit: 1);
    if (exists.isEmpty) return candidate;
    next++;
  }
}

Future<String> once(
  Transaction txn,
  String scope,
  String key,
  Object payload,
  String? actorId,
  Future<String> Function() operation,
) async {
  if (key.trim().isEmpty)
    throw ArgumentError('Clé de l’opération obligatoire.');
  final digest = sha256Text(jsonEncode(payload));
  final previous = await txn.query('qsm_operation_keys',
      where: 'scope = ? AND request_key = ?',
      whereArgs: [scope, key],
      limit: 1);
  if (previous.isNotEmpty) {
    final receipt = previous.single;
    if (receipt['payload_hash'] != digest || receipt['actor_id'] != actorId) {
      throw StateError('Cette clé est déjà associée à une autre opération.');
    }
    return receipt['result_id'] as String;
  }
  final id = await operation();
  await txn.insert('qsm_operation_keys', {
    'scope': scope,
    'request_key': key,
    'result_id': id,
    'payload_hash': digest,
    'actor_id': actorId,
    'created_at': utcNow(),
  });
  return id;
}
