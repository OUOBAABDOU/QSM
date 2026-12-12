import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import 'mobile_store_access.dart';
import 'mobile_store_ledger.dart';
import 'mobile_store_protocol.dart';
import 'operation_transaction.dart';
import 'security_repository.dart';

class MobileStoreControls {
  static MobileRow _quota(MobileRow row) => {
        'device_id': row['device_id'],
        'register_id': row['register_id'],
        'product_id': row['product_id'],
        'location_id': row['location_id'],
        'granted_qty': mobileQuantity(row['granted'] as int),
        'used_qty': mobileQuantity(row['used'] as int),
      };

  static Future<List<MobileRow>> publishRegisters(
      Transaction txn, String device, MobileActor actor, MobileRow body) async {
    if (!{'OWNER', 'CASHIER'}.contains(actor.role)) {
      throw MobileStoreAccess.denied;
    }
    await MobileStoreAccess.require(txn, actor, 'cash.manage');
    final incoming = mobileRows(body['registers'], 100);
    final seen = <String>{};
    await txn.update('qsm_mobile_registers', {'active': 0},
        where: 'device_id = ?', whereArgs: [device]);
    for (final row in incoming) {
      final id = mobileText(row, 'register_id', 64);
      final name = mobileText(row, 'name', 100);
      final location = row['location_id'] == null
          ? null
          : mobileText(row, 'location_id', 100);
      if (!seen.add(id)) throw invalidMobileRequest;
      if (location != null &&
          (await txn.query('stock_locations',
                  columns: ['id'],
                  where: 'server_id = ? AND active = 1',
                  whereArgs: [location]))
              .isEmpty) {
        throw const MobileStoreError(409, 'LOCATION_NOT_FOUND',
            'L’emplacement de la caisse est inconnu.');
      }
      final values = {'name': name, 'location_id': location, 'active': 1};
      final updated = await txn.update('qsm_mobile_registers', values,
          where: 'device_id = ? AND register_id = ?', whereArgs: [device, id]);
      if (updated == 0) {
        await txn.insert('qsm_mobile_registers',
            {...values, 'device_id': device, 'register_id': id});
      }
    }
    return [
      for (final row in await txn.query('qsm_mobile_quotas',
          where: 'device_id = ?', whereArgs: [device]))
        _quota(row),
    ];
  }

  static Future<MobileRow> stock(Transaction txn) async => {
        'registers': await txn.rawQuery('''
          SELECT r.*, d.name AS device_name FROM qsm_mobile_registers r
          JOIN qsm_mobile_devices d ON r.device_id = d.id
          JOIN qsm_users u ON d.user_id = u.id
          WHERE r.active = 1 AND u.is_active = 1 ORDER BY d.name, r.name
        '''),
        'stock': [
          for (final row in await txn.rawQuery('''
            SELECT p.server_id AS product_id, p.sku, p.name AS product_name,
              l.server_id AS location_id, l.code AS location_code, b.micros,
              COALESCE((SELECT SUM(q.granted - q.used) FROM qsm_mobile_quotas q
                WHERE q.product_id = b.product_id AND q.location_id = b.location_id), 0) AS reserved
            FROM qsm_mobile_balances b INNER JOIN products p ON b.product_id = p.server_id
            INNER JOIN stock_locations l ON b.location_id = l.server_id
            WHERE p.active = 1 AND l.active = 1 ORDER BY p.sku, l.code
          '''))
            {
              'product_id': row['product_id'],
              'location_id': row['location_id'],
              'sku': row['sku'],
              'product_name': row['product_name'],
              'location_code': row['location_code'],
              'free_qty': mobileQuantity(
                  (row['micros'] as int) - (row['reserved'] as int)),
            },
        ],
        'quotas': [
          for (final row in await txn.query('qsm_mobile_quotas')) _quota(row)
        ],
      };

  static Future<MobileRow> grant(
      Transaction txn, MobileActor actor, String? key, MobileRow body) async {
    if (key == null || key.length > 80) throw invalidMobileRequest;
    final device = mobileText(body, 'device_id', 64);
    final register = mobileText(body, 'register_id', 64);
    final product = mobileText(body, 'product_id', 100);
    final location = mobileText(body, 'location_id', 100);
    final quantity = mobileMicros(body['quantity']);
    if (quantity <= 0) throw invalidMobileRequest;
    final address = [device, register, product, location];
    const match =
        'device_id = ? AND register_id = ? AND product_id = ? AND location_id = ?';
    try {
      await once(txn, 'mobile_quota', key,
          [device, register, product, location, quantity], actor.id, () async {
        final registers = await txn.rawQuery('''
          SELECT r.location_id FROM qsm_mobile_registers r
          JOIN qsm_mobile_devices d ON d.id = r.device_id JOIN qsm_users u ON u.id = d.user_id
          WHERE r.device_id = ? AND r.register_id = ? AND r.active = 1 AND u.is_active = 1
        ''', [device, register]);
        if (registers.isEmpty ||
            registers.single['location_id'] != null &&
                registers.single['location_id'] != location) {
          throw const MobileStoreError(409, 'LOCATION_NOT_FOUND',
              'La caisse est inactive ou liée à un autre emplacement.');
        }
        if (quantity > await MobileStoreLedger.freeAt(txn, product, location)) {
          throw const MobileStoreError(409, 'STOCK_RESERVED_OFFLINE',
              'La quantité dépasse le stock libre du magasin.');
        }
        final existing = (await txn.query('qsm_mobile_quotas',
                where: match, whereArgs: address))
            .singleOrNull;
        if ((existing?['granted'] as int? ?? 0) + quantity > maxMobileMicros) {
          throw invalidMobileRequest;
        }
        if (existing == null) {
          await txn.insert('qsm_mobile_quotas', {
            'device_id': device,
            'register_id': register,
            'product_id': product,
            'location_id': location,
            'granted': quantity,
          });
        } else {
          await txn.update('qsm_mobile_quotas',
              {'granted': (existing['granted'] as int) + quantity},
              where: match, whereArgs: address);
        }
        await appendAudit(txn,
            action: 'MOBILE_QUOTA_GRANTED',
            entity: 'device',
            id: device,
            actorId: actor.id,
            details: {
              'product': product,
              'location': location,
              'quantity': quantity
            });
        return key;
      });
    } on StateError {
      throw const MobileStoreError(
          409, 'REPLAY_CONFLICT', 'Cette demande d’attribution existe déjà.');
    }
    return _quota(
        (await txn.query('qsm_mobile_quotas', where: match, whereArgs: address))
            .single);
  }

  static MobileRow _conflict(MobileRow row) => {
        ...mobileObject(jsonDecode(row['report'] as String)),
        'decision': row['decision'],
        'decision_note': row['decision_note'],
        'decided_at': row['decided_at'],
        if (row.containsKey('device_name')) 'device_name': row['device_name'],
      };

  static Future<MobileRow> exchange(
      Transaction txn, String device, MobileActor actor, MobileRow body) async {
    final awaiting = body['awaiting'];
    if (awaiting is! List ||
        awaiting.length > 200 ||
        awaiting.any((id) => id is! String || id.length > 64)) {
      throw invalidMobileRequest;
    }
    final confirmed = <String>[];
    for (final row in mobileRows(body['reports'], 10)) {
      final id = mobileText(row, 'id', 64);
      final direction = mobileText(row, 'direction', 10);
      if (!{'OUTGOING', 'INCOMING'}.contains(direction) ||
          row['retryable'] is! bool) {
        throw invalidMobileRequest;
      }
      final report = {
        'id': id,
        'operation_id': mobileText(row, 'operation_id', 64),
        'direction': direction,
        'reference': mobileText(row, 'reference', 240),
        'author': actor.name,
        'reason': mobileText(row, 'reason', 800),
        'evidence': mobileObject(row['evidence']),
        'retryable': row['retryable'],
      };
      final stored = (await txn
              .query('qsm_mobile_conflicts', where: 'id = ?', whereArgs: [id]))
          .singleOrNull;
      if (stored == null) {
        await txn.insert('qsm_mobile_conflicts', {
          'id': id,
          'device_id': device,
          'report': mobileCanonicalJson(report),
        });
      } else if (stored['device_id'] != device ||
          stored['report'] != mobileCanonicalJson(report)) {
        throw const MobileStoreError(409, 'REPLAY_CONFLICT',
            'Ce conflit correspond à un autre signalement.');
      }
      confirmed.add(id);
    }
    return {
      'confirmed': confirmed,
      'decisions': [
        for (final row in await txn.query('qsm_mobile_conflicts',
            where: 'device_id = ? AND decision IS NOT NULL',
            whereArgs: [device]))
          if (awaiting.contains(row['id']) || confirmed.contains(row['id']))
            _conflict(row),
      ],
    };
  }

  static Future<List<MobileRow>> conflicts(Transaction txn) async => [
        for (final row in await txn.rawQuery('''
          SELECT c.*, d.name AS device_name FROM qsm_mobile_conflicts c
          JOIN qsm_mobile_devices d ON d.id = c.device_id ORDER BY c.rowid DESC LIMIT 200
        ''')) _conflict(row),
      ];

  static Future<MobileRow> decide(
      Transaction txn, MobileActor actor, String id, MobileRow body) async {
    final decision = mobileText(body, 'decision', 10);
    final note = mobileText(body, 'note', 800);
    final row = (await txn
            .query('qsm_mobile_conflicts', where: 'id = ?', whereArgs: [id]))
        .singleOrNull;
    if (row == null ||
        row['decision'] != null ||
        !{'RETRY', 'RESOLVED'}.contains(decision) ||
        decision == 'RETRY' && _conflict(row)['retryable'] != true) {
      throw invalidMobileRequest;
    }
    final changes = {
      'decision': decision,
      'decision_note': note,
      'decided_at': utcNow()
    };
    await txn.update('qsm_mobile_conflicts', changes,
        where: 'id = ?', whereArgs: [id]);
    await appendAudit(txn,
        action: 'MOBILE_CONFLICT_DECIDED',
        entity: 'store_conflict',
        id: id,
        actorId: actor.id,
        details: {'decision': decision});
    return _conflict({...row, ...changes});
  }
}
