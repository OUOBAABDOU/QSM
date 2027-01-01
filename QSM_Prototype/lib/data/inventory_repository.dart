import 'dart:math';

import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import 'operation_transaction.dart';
import 'security_repository.dart';
import 'stock_ledger.dart';
import 'stock_repository.dart';
import 'store_operation_queue.dart';

class InventoryRepository {
  InventoryRepository(this.session);
  final QsmSession session;
  Database get _db => session.repository.db;
  final _uuid = const Uuid();

  Future<T> _change<T>(Future<T> Function(Transaction) operation) =>
      _db.transaction((txn) async {
        await session.check('stock.adjust', executor: txn);
        return operation(txn);
      });

  Future<List<Map<String, Object?>>> counts() async {
    await session.check('stock.read');
    return _db.rawQuery('''
      SELECT c.*, l.name AS location_name FROM stock_counts c
      JOIN stock_locations l ON l.id = c.location_id ORDER BY c.created_at DESC
    ''');
  }

  Future<List<Map<String, Object?>>> countLines(String id) async {
    await session.check('stock.read');
    return _loadCountLines(_db, id);
  }

  Future<List<Map<String, Object?>>> _loadCountLines(
          DatabaseExecutor db, String id) =>
      db.rawQuery('''
        SELECT cl.*, p.name AS product_name, p.sku, p.unit FROM stock_count_lines cl
        JOIN products p ON p.id = cl.product_id WHERE cl.count_id = ? ORDER BY p.name
      ''', [id]);

  Future<String> openCount(
          String number, String location, List<String> products, String key) =>
      _change((txn) => once(txn, 'inventory.open', key,
              [number, location, products], session.userId, () async {
            if (number.trim().isEmpty || products.isEmpty)
              throw ArgumentError('Référence et périmètre obligatoires.');
            await StockLedger.requireLocation(txn, location);
            final id = _uuid.v4();
            await txn.insert('stock_counts', {
              'id': id,
              'number': number.trim(),
              'location_id': location,
              'status': 'COUNTING',
              'created_by': session.userId,
              'created_at': utcNow()
            });
            for (final product in products.toSet()) {
              await txn.insert('stock_count_lines', {
                'id': _uuid.v4(),
                'count_id': id,
                'product_id': product,
                'theoretical_quantity':
                    await StockRepository.balanceIn(txn, product, location)
              });
            }
            await session.audit(txn, 'INVENTORY_OPENED', 'stock_count', id);
            return id;
          }));

  Future<void> count(String id, String lineId, double quantity, String? note) =>
      _change((txn) async {
        if (quantity < 0 || !quantity.isFinite)
          throw ArgumentError('Comptage positif ou nul obligatoire.');
        await _find(txn, 'stock_counts', id, {'COUNTING'});
        final updated = await txn.update('stock_count_lines',
            {'counted_quantity': quantity, 'note': note?.trim()},
            where: 'id = ? AND count_id = ?', whereArgs: [lineId, id]);
        if (updated != 1) throw StateError('Ligne de comptage introuvable.');
        await session.audit(txn, 'ITEM_COUNTED', 'stock_count', id,
            details: {'line': lineId, 'quantity': quantity});
      });

  Future<void> closeCount(String id, {bool cancel = false}) =>
      _change((txn) async {
        final header = await _find(txn, 'stock_counts', id, {'COUNTING'});
        final location = header['location_id'] as String;
        if (!cancel) {
          final lines = await _loadCountLines(txn, id);
          final shared =
              <({String productId, String locationId, double delta})>[];
          for (final line in lines) {
            final counted = line['counted_quantity'] as num?;
            if (counted == null)
              throw StateError(
                  'Renseigner chaque comptage, y compris les quantités nulles.');
            final product = line['product_id'] as String;
            final snapshot = (line['theoretical_quantity'] as num).toDouble();
            final current =
                await StockRepository.balanceIn(txn, product, location);
            if (!_same(snapshot, current)) {
              throw StateError(
                  'Le stock de ${line['sku']} · ${line['product_name']} a changé depuis l’ouverture '
                  '(${snapshot.toStringAsFixed(6)} → ${current.toStringAsFixed(6)} ${line['unit']}). '
                  'Annule cet inventaire puis ouvre un nouveau comptage.');
            }
            final delta = counted - snapshot;
            if (_same(delta.toDouble(), 0)) continue;
            final note = line['note'] as String?;
            if (note == null || note.trim().isEmpty)
              throw StateError('Un motif est obligatoire pour chaque écart.');
            await _adjust(txn, product, location, delta.toDouble(),
                header['number'] as String, note);
            shared.add((
              productId: product,
              locationId: location,
              delta: delta.toDouble()
            ));
          }
          await StoreOperationQueue.recordAdjustment(txn,
              lines: shared,
              reference: header['number'] as String,
              actorId: session.userId);
        }
        await txn.update(
            'stock_counts',
            {
              'status': cancel ? 'CANCELLED' : 'POSTED',
              'posted_at': utcNow(),
              'posted_by': session.userId
            },
            where: 'id = ?',
            whereArgs: [id]);
        await session.audit(
            txn,
            cancel ? 'INVENTORY_CANCELLED' : 'INVENTORY_POSTED',
            'stock_count',
            id);
      });

  Future<String> adjustment(String product, String location, double delta,
          String reason, String key) =>
      _change((txn) => once(txn, 'stock.adjust', key,
              [product, location, delta, reason], session.userId, () async {
            if (reason.trim().isEmpty || !delta.isFinite || delta == 0) {
              throw ArgumentError('Quantité non nulle et motif obligatoires.');
            }
            final reference = 'AJ-${_uuid.v4()}';
            await _adjust(
                txn, product, location, delta, reference, reason.trim());
            await StoreOperationQueue.recordAdjustment(txn,
                lines: [
                  (productId: product, locationId: location, delta: delta)
                ],
                reference: reference,
                actorId: session.userId);
            await session.audit(txn, 'STOCK_ADJUSTED', 'stock', reference,
                details: {
                  'product': product,
                  'location': location,
                  'delta': delta,
                  'reason': reason
                });
            return reference;
          }));

  Future<void> _adjust(Transaction txn, String product, String location,
      double delta, String reference, String reason) async {
    if (delta > 0) {
      await StockLedger.deposit(txn,
          productId: product,
          locationId: location,
          portion: StockPortion(delta),
          movement: 'ADJUSTMENT_IN',
          reference: reference,
          note: reason,
          storeShared: true);
    } else {
      await StockLedger.withdraw(txn,
          productId: product,
          locationId: location,
          quantity: -delta,
          movement: 'ADJUSTMENT_OUT',
          reference: reference,
          note: reason,
          storeShared: true);
    }
  }

  Future<List<Map<String, Object?>>> transfers() async {
    await session.check('stock.read');
    return _db.rawQuery('''
      SELECT t.*, a.name AS source, b.name AS destination FROM stock_transfer_headers t
      JOIN stock_locations a ON a.id = t.source_location_id
      JOIN stock_locations b ON b.id = t.destination_location_id ORDER BY t.created_at DESC
    ''');
  }

  Future<List<Map<String, Object?>>> transferLines(String id) async {
    await session.check('stock.read');
    return _transferLines(_db, id);
  }

  Future<List<Map<String, Object?>>> _transferLines(
          DatabaseExecutor db, String id) =>
      db.rawQuery('''
    SELECT tl.*, p.name AS product_name, p.sku, p.unit FROM stock_transfer_lines tl
    JOIN products p ON p.id = tl.product_id WHERE tl.transfer_id = ? ORDER BY p.name
  ''', [id]);

  Future<String> openTransfer(String number, String origin, String destination,
          Map<String, double> quantities, String key) =>
      _change((txn) => once(
              txn,
              'transfer.open',
              key,
              [number, origin, destination, quantities],
              session.userId, () async {
            if (number.trim().isEmpty ||
                origin == destination ||
                quantities.isEmpty ||
                quantities.values
                    .any((quantity) => !quantity.isFinite || quantity <= 0)) {
              throw ArgumentError(
                  'Référence, deux emplacements différents et quantités positives requis.');
            }
            await StockLedger.requireLocation(txn, origin);
            await StockLedger.requireLocation(txn, destination);
            final id = _uuid.v4();
            await txn.insert('stock_transfer_headers', {
              'id': id,
              'number': number.trim(),
              'source_location_id': origin,
              'destination_location_id': destination,
              'status': 'DRAFT',
              'created_by': session.userId,
              'created_at': utcNow()
            });
            for (final entry in quantities.entries) {
              await txn.insert('stock_transfer_lines', {
                'id': _uuid.v4(),
                'transfer_id': id,
                'product_id': entry.key,
                'quantity': entry.value
              });
            }
            await session.audit(txn, 'TRANSFER_CREATED', 'transfer', id);
            return id;
          }));

  Future<void> ship(String id) => _change((txn) async {
        final header =
            await _find(txn, 'stock_transfer_headers', id, {'DRAFT'});
        final origin = header['source_location_id'] as String;
        await StockLedger.requireLocation(
            txn, header['destination_location_id'] as String);
        for (final line in await _transferLines(txn, id)) {
          final lineId = line['id'] as String;
          final parts = await StockLedger.withdraw(txn,
              productId: line['product_id'] as String,
              locationId: origin,
              quantity: (line['quantity'] as num).toDouble(),
              movement: 'TRANSFER_OUT',
              lineId: lineId,
              serialStatus: 'IN_TRANSIT',
              reference: header['number'] as String);
          final posted =
              parts.fold<double>(0, (total, part) => total + part.quantity);
          await txn.update('stock_transfer_lines', {'quantity': posted},
              where: 'id = ?', whereArgs: [lineId]);
        }
        await txn.update('stock_transfer_headers',
            {'status': 'SHIPPED', 'shipped_at': utcNow()},
            where: 'id = ?', whereArgs: [id]);
        await session.audit(txn, 'TRANSFER_SHIPPED', 'transfer', id);
      });

  Future<void> cancelTransfer(String id) => _change((txn) async {
        await _find(txn, 'stock_transfer_headers', id, {'DRAFT'});
        await txn.update('stock_transfer_headers', {'status': 'CANCELLED'},
            where: 'id = ?', whereArgs: [id]);
        await session.audit(txn, 'TRANSFER_CANCELLED', 'transfer', id);
      });

  Future<List<Map<String, Object?>>> transitParts(String line) async {
    await session.check('stock.read');
    return _parts(_db, line);
  }

  Future<List<Map<String, Object?>>> _parts(DatabaseExecutor db, String line) =>
      db.rawQuery('''
    SELECT sm.lot_id, sm.serial_id, l.lot_number, s.serial_number,
      SUM(CASE sm.movement_type WHEN 'TRANSFER_OUT' THEN sm.quantity ELSE -sm.quantity END) AS remaining
    FROM stock_movements sm LEFT JOIN stock_lots l ON l.id = sm.lot_id
    LEFT JOIN stock_serial_numbers s ON s.id = sm.serial_id
    WHERE sm.source_line_id = ? AND sm.movement_type IN ('TRANSFER_OUT','TRANSFER_IN')
    GROUP BY sm.lot_id, sm.serial_id HAVING remaining > 0
  ''', [line]);

  Future<String> receive(
          String transfer, String lineId, double quantity, String key,
          {String? lotId, String? serialId}) =>
      _change((txn) => once(
              txn,
              'transfer.receive',
              key,
              [transfer, lineId, quantity, lotId, serialId],
              session.userId, () async {
            if (!quantity.isFinite ||
                quantity <= 0 ||
                (serialId != null && quantity != 1)) {
              throw ArgumentError('Quantité de réception invalide.');
            }
            final header = await _find(txn, 'stock_transfer_headers', transfer,
                {'SHIPPED', 'PARTIALLY_RECEIVED'});
            final lines = await _transferLines(txn, transfer);
            final candidates = lines.where((line) => line['id'] == lineId);
            if (candidates.isEmpty)
              throw StateError('Cette ligne n’appartient pas à ce transfert.');
            final line = candidates.single;
            final parts = (await _parts(txn, lineId)).where((row) =>
                row['lot_id'] == lotId && row['serial_id'] == serialId);
            if (parts.isEmpty)
              throw StateError(
                  'Aucune quantité en transit pour ce lot ou numéro de série.');
            final remaining = (parts.single['remaining'] as num).toDouble();
            if (quantity > remaining && !_same(quantity, remaining))
              throw StateError('La quantité dépasse le solde expédié.');
            final posted = min(quantity, remaining);
            await StockLedger.deposit(txn,
                productId: line['product_id'] as String,
                locationId: header['destination_location_id'] as String,
                portion: StockPortion(posted, lotId: lotId, serialId: serialId),
                movement: 'TRANSFER_IN',
                lineId: lineId,
                reference: header['number'] as String);
            final shipped = (line['quantity'] as num).toDouble();
            final received = (line['received'] as num) + posted;
            await txn.update(
                'stock_transfer_lines',
                {
                  'received':
                      _same(shipped, received.toDouble()) ? shipped : received
                },
                where: 'id = ?',
                whereArgs: [lineId]);
            final pending = await txn.query('stock_transfer_lines',
                columns: ['id'],
                where: 'transfer_id = ? AND received < quantity',
                whereArgs: [transfer],
                limit: 1);
            await txn.update(
                'stock_transfer_headers',
                {
                  'status': pending.isEmpty ? 'RECEIVED' : 'PARTIALLY_RECEIVED',
                  if (pending.isEmpty) 'received_at': utcNow()
                },
                where: 'id = ?',
                whereArgs: [transfer]);
            await session.audit(txn, 'TRANSFER_RECEIVED', 'transfer', transfer,
                details: {
                  'line': lineId,
                  'quantity': posted,
                  'lot': lotId,
                  'serial': serialId
                });
            return transfer;
          }));

  Future<Map<String, Object?>> _find(DatabaseExecutor db, String table,
      String id, Set<String> statuses) async {
    final rows =
        await db.query(table, where: 'id = ?', whereArgs: [id], limit: 1);
    if (rows.isEmpty || !statuses.contains(rows.single['status'])) {
      throw StateError(
          'Cette opération n’est plus disponible pour ce document.');
    }
    return rows.single;
  }

  bool _same(double a, double b) =>
      (a - b).abs() <= max(a.abs(), b.abs()) * 1e-12;
}
