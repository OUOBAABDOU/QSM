import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../models/product_unit.dart';
import 'operation_transaction.dart';
import 'security_repository.dart';

class ProductUnitsRepository {
  ProductUnitsRepository(this.db);

  final DatabaseExecutor db;

  Future<void> saveBaseConsignment({required String productId, required int amountMinor, QsmSession? actor}) async {
    if (amountMinor < 0) throw ArgumentError('La consigne ne peut pas être négative.');
    await inTransaction(db, (txn) async {
      await actor?.check('products.manage', executor: txn);
      final changed = await txn.update('products', {'consignment_minor': amountMinor}, where: 'id = ? AND active = 1', whereArgs: [productId]);
      if (changed != 1) throw StateError('Produit introuvable ou archivé.');
      await actor?.audit(txn, 'PRODUCT_CONSIGNMENT_CHANGED', 'product', productId, details: {'amount_minor': amountMinor});
    });
  }

  Future<List<ProductUnit>> list({String? productId}) async {
    final rows = await db.query('product_unit_conversions',
        where: productId == null ? null : 'product_id = ?',
        whereArgs: productId == null ? null : [productId],
        orderBy: 'name COLLATE NOCASE');
    return rows.map(ProductUnit.fromRow).toList();
  }

  Future<Map<String, List<ProductUnit>>> byProduct() async {
    final result = <String, List<ProductUnit>>{};
    for (final unit in await list()) {
      (result[unit.productId] ??= []).add(unit);
    }
    return result;
  }

  Future<String> save({
    required String productId,
    required String name,
    required double stockFactor,
    int consignmentMinor = 0,
    String? previousId,
    QsmSession? actor,
  }) async {
    final label = name.trim();
    if (label.isEmpty || !stockFactor.isFinite || stockFactor <= 0 || consignmentMinor < 0) {
      throw ArgumentError(
          'Saisis un nom d’unité et un nombre d’unités de stock supérieur à zéro.');
    }
    return inTransaction(db, (txn) async {
      await actor?.check('products.manage', executor: txn);
      final products = await txn.query('products',
          columns: ['unit'],
          where: 'id = ? AND active = 1',
          whereArgs: [productId]);
      if (products.isEmpty) throw StateError('Produit introuvable ou archivé.');
      final normalized = label.toLowerCase();
      if ((products.single['unit'] as String).trim().toLowerCase() ==
          normalized) {
        throw ArgumentError('Ce nom est déjà utilisé par l’unité de stock.');
      }
      final existing =
          await ProductUnitsRepository(txn).list(productId: productId);
      if (existing.any((unit) =>
          unit.id != previousId && unit.name.toLowerCase() == normalized)) {
        throw ArgumentError('Cette unité est déjà définie pour ce produit.');
      }
      if (previousId != null) {
        final previous =
            existing.where((unit) => unit.id == previousId).firstOrNull;
        if (previous == null) {
          throw StateError(
              'Cette conversion a changé. Rouvre la fiche du produit.');
        }
        if (previous.name == label && previous.stockFactor == stockFactor && previous.consignmentMinor == consignmentMinor) {
          return previous.id;
        }
        await txn.delete('product_unit_conversions',
            where: 'id = ?', whereArgs: [previous.id]);
      }
      final id = const Uuid().v4();
      await txn.insert('product_unit_conversions', {
        'id': id,
        'product_id': productId,
        'name': label,
        'stock_factor': stockFactor,
        'consignment_minor': consignmentMinor,
      });
      await actor
          ?.audit(txn, 'PRODUCT_UNIT_SAVED', 'product', productId, details: {
        'name': label,
        'stock_factor': stockFactor,
        'consignment_minor': consignmentMinor,
      });
      return id;
    });
  }

  Future<void> remove(ProductUnit unit, {QsmSession? actor}) =>
      inTransaction(db, (txn) async {
        await actor?.check('products.manage', executor: txn);
        final removed = await txn.delete('product_unit_conversions',
            where: 'id = ? AND product_id = ?',
            whereArgs: [unit.id, unit.productId]);
        if (removed != 1) {
          throw StateError(
              'Cette conversion a changé. Rouvre la fiche du produit.');
        }
        await actor?.audit(
            txn, 'PRODUCT_UNIT_REMOVED', 'product', unit.productId,
            details: {'name': unit.name});
      });

  Future<({double quantity, double unitPrice, Map<String, Object?> snapshot})>
      forLine({
    required String productId,
    required double quantity,
    required double unitPrice,
    String? conversionId,
  }) async {
    if (conversionId == null) {
      return (
        quantity: quantity,
        unitPrice: unitPrice,
        snapshot: const <String, Object?>{},
      );
    }
    final rows = await db.query('product_unit_conversions',
        where: 'id = ? AND product_id = ?',
        whereArgs: [conversionId, productId]);
    if (rows.isEmpty) {
      throw StateError(
          'L’unité choisie a changé ou ne correspond pas au produit. Rouvre le formulaire.');
    }
    final conversion = ProductUnit.fromRow(rows.single);
    final stockQuantity = quantity * conversion.stockFactor;
    final stockPrice = unitPrice / conversion.stockFactor;
    if (!stockQuantity.isFinite ||
        stockQuantity <= 0 ||
        !stockPrice.isFinite ||
        (unitPrice > 0 && stockPrice == 0)) {
      throw ArgumentError(
          'La quantité ou le prix converti dépasse la précision disponible.');
    }
    return (
      quantity: stockQuantity,
      unitPrice: stockPrice,
      snapshot: {
        'entered_unit': conversion.name,
        'entered_quantity': quantity,
        'entered_unit_price': unitPrice,
        'stock_factor': conversion.stockFactor,
      },
    );
  }
}
