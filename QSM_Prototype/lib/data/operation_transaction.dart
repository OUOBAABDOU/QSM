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
