import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../models/site_material_input.dart';
import 'mobile_store_scope.dart';
import 'stock_ledger.dart';

class SiteRepository {
  SiteRepository(this.db, {Uuid? uuid}) : _uuid = uuid ?? const Uuid();

  final Database db;
  final Uuid _uuid;

  String _now() => DateTime.now().toUtc().toIso8601String();

  Future<String> createSite({
    required String code,
    required String name,
    String? customerId,
    String? address,
    String? managerName,
    String? managerPhone,
    String? startDate,
    String? expectedEndDate,
    String? notes,
    String? createdBy,
  }) async {
    if (code.trim().isEmpty || name.trim().isEmpty) {
      throw ArgumentError('Le code et le nom du chantier sont obligatoires.');
    }
    final id = _uuid.v4();
    final now = _now();
    await db.insert('construction_sites', {
      'id': id,
      'site_code': code.trim(),
      'name': name.trim(),
      'customer_id': customerId,
      'address': address,
      'manager_name': managerName,
      'manager_phone': managerPhone,
      'start_date': startDate,
      'expected_end_date': expectedEndDate,
      'status': 'ACTIVE',
      'notes': notes,
      'created_by': createdBy,
      'created_at': now,
      'updated_at': now,
    });
    return id;
  }

  Future<void> setSiteStatus(String siteId, String status) async {
    const allowed = ['ACTIVE', 'ON_HOLD', 'COMPLETED', 'CANCELLED'];
    if (!allowed.contains(status)) throw ArgumentError('Statut invalide.');
    final result = await db.update(
        'construction_sites',
        {
          'status': status,
          'updated_at': _now(),
          if (status == 'COMPLETED') 'actual_end_date': _now(),
        },
        where: 'id = ?',
        whereArgs: [siteId]);
    if (result == 0) throw StateError('Chantier introuvable.');
  }

  Future<String> dispatchMaterial({
    required String siteId,
    required SiteMaterialInput input,
    String? reference,
    String? createdBy,
  }) async {
    _validateInput(input);
    return db.transaction((txn) async {
      await MobileStoreScope.requireStandaloneStock(txn, 'L’affectation à un chantier');
      final site = await txn.query('construction_sites',
          columns: ['id'],
          where: "id = ? AND status = 'ACTIVE'",
          whereArgs: [siteId],
          limit: 1);
      if (site.isEmpty) throw StateError('Chantier introuvable ou non actif.');

      final product = await txn.query('products',
          columns: ['id'],
          where: 'id = ?',
          whereArgs: [input.productId],
          limit: 1);
      if (product.isEmpty) throw StateError('Produit introuvable.');

      final balance = (await StockLedger.available(
              txn, input.productId, input.stockLocationId))
          .where((portion) => portion.lotId == null && portion.serialId == null)
          .fold<double>(0, (total, portion) => total + portion.quantity);
      if (balance < input.quantity) {
        throw StateError('Stock insuffisant. Disponible : $balance');
      }

      final now = _now();
      final movementId = await StockLedger.record(txn,
          productId: input.productId,
          movement: 'ISSUE',
          quantity: input.quantity,
          fromLocationId: input.stockLocationId,
          reference: reference ?? 'CHANTIER:$siteId',
          note: 'Affectation de matériel au chantier');

      final txId = _uuid.v4();
      await txn.insert('site_material_transactions', {
        'id': txId,
        'site_id': siteId,
        'product_id': input.productId,
        'transaction_type': 'DISPATCH',
        'quantity': input.quantity,
        'stock_location_id': input.stockLocationId,
        'stock_movement_id': movementId,
        'unit_cost': input.unitCost,
        'lot_number': input.lotNumber,
        'serial_number': input.serialNumber,
        'reference': reference,
        'note': input.note,
        'created_by': createdBy,
        'created_at': now,
      });
      return txId;
    });
  }

  Future<String> returnMaterial({
    required String siteId,
    required SiteMaterialInput input,
    String? reference,
    String? createdBy,
  }) async {
    _validateInput(input);
    return db.transaction((txn) async {
      await MobileStoreScope.requireStandaloneStock(txn, 'Le retour de chantier');
      final site = await txn.query('construction_sites',
          columns: ['id'],
          where: "id = ? AND status = 'ACTIVE'",
          whereArgs: [siteId],
          limit: 1);
      if (site.isEmpty) throw StateError('Chantier introuvable ou non actif.');

      final available = await _siteBalance(txn, siteId, input.productId,
          lotNumber: input.lotNumber, serialNumber: input.serialNumber);
      if (available < input.quantity) {
        throw StateError(
            'Quantité disponible sur le chantier insuffisante : $available');
      }

      final now = _now();
      final movementId = await StockLedger.record(txn,
          productId: input.productId,
          movement: 'RECEIPT',
          quantity: input.quantity,
          toLocationId: input.stockLocationId,
          reference: reference ?? 'RETOUR_CHANTIER:$siteId',
          note: 'Retour de matériel depuis le chantier');

      final txId = _uuid.v4();
      await txn.insert('site_material_transactions', {
        'id': txId,
        'site_id': siteId,
        'product_id': input.productId,
        'transaction_type': 'RETURN',
        'quantity': input.quantity,
        'stock_location_id': input.stockLocationId,
        'stock_movement_id': movementId,
        'unit_cost': input.unitCost,
        'lot_number': input.lotNumber,
        'serial_number': input.serialNumber,
        'reference': reference,
        'note': input.note,
        'created_by': createdBy,
        'created_at': now,
      });
      return txId;
    });
  }

  Future<String> recordConsumption({
    required String siteId,
    required String productId,
    required double quantity,
    double unitCost = 0,
    String? lotNumber,
    String? serialNumber,
    String? note,
    String? createdBy,
  }) async {
    if (!quantity.isFinite ||
        quantity <= 0 ||
        !unitCost.isFinite ||
        unitCost < 0) {
      throw ArgumentError('Quantité ou coût invalide.');
    }
    if (serialNumber != null && quantity != 1) {
      throw ArgumentError(
          'Pour un numéro de série, la quantité doit être égale à 1.');
    }
    return db.transaction((txn) async {
      final site = await txn.query('construction_sites',
          columns: ['id'],
          where: "id = ? AND status = 'ACTIVE'",
          whereArgs: [siteId],
          limit: 1);
      if (site.isEmpty) throw StateError('Chantier introuvable ou non actif.');

      final available = await _siteBalance(txn, siteId, productId,
          lotNumber: lotNumber, serialNumber: serialNumber);
      if (available < quantity) {
        throw StateError('Matériel insuffisant sur le chantier : $available');
      }

      final id = _uuid.v4();
      await txn.insert('site_material_transactions', {
        'id': id,
        'site_id': siteId,
        'product_id': productId,
        'transaction_type': 'CONSUMPTION',
        'quantity': quantity,
        'unit_cost': unitCost,
        'lot_number': lotNumber,
        'serial_number': serialNumber,
        'note': note,
        'created_by': createdBy,
        'created_at': _now(),
      });
      return id;
    });
  }

  Future<double> _siteBalance(
      DatabaseExecutor txn, String siteId, String productId,
      {String? lotNumber, String? serialNumber}) async {
    final filters = <String>['site_id = ?', 'product_id = ?'];
    final args = <Object?>[siteId, productId];
    if (lotNumber != null) {
      filters.add('lot_number = ?');
      args.add(lotNumber);
    }
    if (serialNumber != null) {
      filters.add('serial_number = ?');
      args.add(serialNumber);
    }
    final rows = await txn.rawQuery('''
      SELECT COALESCE(SUM(CASE
        WHEN transaction_type IN ('DISPATCH','ADJUSTMENT_IN') THEN quantity
        WHEN transaction_type IN ('RETURN','CONSUMPTION','ADJUSTMENT_OUT') THEN -quantity
        ELSE 0 END), 0) AS balance
      FROM site_material_transactions
      WHERE ${filters.join(' AND ')}
    ''', args);
    return (rows.first['balance'] as num).toDouble();
  }

  void _validateInput(SiteMaterialInput input) {
    if (!input.quantity.isFinite ||
        input.quantity <= 0 ||
        !input.unitCost.isFinite ||
        input.unitCost < 0) {
      throw ArgumentError('Quantité ou coût unitaire invalide.');
    }
    if (input.serialNumber != null && input.quantity != 1) {
      throw ArgumentError(
          'Pour un numéro de série, la quantité doit être égale à 1.');
    }
  }

  Future<List<Map<String, Object?>>> siteBalances(String siteId) async {
    return db.rawQuery('''
      SELECT t.product_id, p.sku, p.name AS product_name, p.unit, SUM(CASE
        WHEN transaction_type IN ('DISPATCH','ADJUSTMENT_IN') THEN quantity
        WHEN transaction_type IN ('RETURN','CONSUMPTION','ADJUSTMENT_OUT') THEN -quantity
        ELSE 0 END) AS available_quantity
      FROM site_material_transactions t JOIN products p ON p.id = t.product_id
      WHERE t.site_id = ?
      GROUP BY t.product_id
      HAVING available_quantity > 0
      ORDER BY p.name
    ''', [siteId]);
  }

  Future<double> estimatedSiteCost(String siteId) async {
    final rows = await db.rawQuery('''
      SELECT COALESCE(SUM(
        CASE WHEN transaction_type = 'DISPATCH' THEN quantity * unit_cost
             WHEN transaction_type = 'RETURN' THEN -quantity * unit_cost
             ELSE 0 END
      ), 0) AS total_cost
      FROM site_material_transactions WHERE site_id = ?
    ''', [siteId]);
    return (rows.first['total_cost'] as num).toDouble();
  }

  Future<List<Map<String, Object?>>> siteHistory(String siteId) {
    return db.rawQuery('''
      SELECT t.*, p.sku, p.name AS product_name, p.unit, l.name AS stock_location_name
      FROM site_material_transactions t
      JOIN products p ON p.id = t.product_id
      LEFT JOIN stock_locations l ON l.id = t.stock_location_id
      WHERE t.site_id = ?
      ORDER BY t.created_at DESC
    ''', [siteId]);
  }

  Future<List<Map<String, Object?>>> listSites(
          {String? status, String? siteId}) =>
      db.rawQuery('''
        SELECT s.*, c.name AS customer_name
        FROM construction_sites s LEFT JOIN customers c ON c.id = s.customer_id
        WHERE (? IS NULL OR s.status = ?) AND (? IS NULL OR s.id = ?)
        ORDER BY s.created_at DESC
      ''', [status, status, siteId, siteId]);
}
