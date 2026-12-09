import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

Future<void> recordPurchaseEvent(
  DatabaseExecutor executor,
  String type,
  String id,
  String action, {
  String? details,
  String? actorId,
}) async {
  await executor.insert('purchase_audit_events', {
    'id': const Uuid().v4(),
    'entity_type': type,
    'entity_id': id,
    'action': action,
    'details': details,
    'actor_id': actorId,
    'created_at': DateTime.now().toUtc().toIso8601String(),
  });
}
