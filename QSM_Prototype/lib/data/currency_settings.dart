import 'dart:convert';

import 'package:sqflite/sqflite.dart';

Future<String> configuredCurrencyCode(DatabaseExecutor db) async {
  final rows = await db.query('qsm_settings',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: ['commercial_document_identity'],
      limit: 1);
  if (rows.isEmpty) return 'XOF';
  final identity = jsonDecode(rows.single['value'] as String);
  return identity is Map && identity['currency'] is String
      ? identity['currency'] as String
      : 'XOF';
}
