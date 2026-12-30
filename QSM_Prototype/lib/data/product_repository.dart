import 'dart:typed_data';

import 'package:pdf/widgets.dart' show Barcode;
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';
import 'app_database.dart';
import 'activity_configuration_repository.dart';
import '../models/product.dart';
import 'mobile_store_scope.dart';
import 'operation_transaction.dart';
import 'security_repository.dart';

typedef SharedProductCode = ({
  String productId,
  String unit,
  double stockFactor
});

class ProductRepository {
  ProductRepository({DatabaseExecutor? executor}) : _executor = executor;

  final DatabaseExecutor? _executor;
  final _uuid = const Uuid();
  DatabaseExecutor get _db => _executor ?? AppDatabase.instance.db;

  Future<List<String>> configuredUnits() async {
    final exists = await _db.rawQuery('''
      SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'activity_units'
    ''');
    if (exists.isEmpty) return productUnits;
    final rows = await _db.query('activity_units',
        columns: ['name'], where: 'active = 1', orderBy: 'name COLLATE NOCASE');
    return [for (final row in rows) row['name'] as String];
  }

  Future<List<ProductField>> customFields() =>
      ActivityConfigurationRepository.productFields(_db);

  Future<Map<String, String>> customFieldValues(String productId) =>
      ActivityConfigurationRepository.fieldValues(_db, productId);

  Future<List<Product>> list({String search = '', String? barcode}) async {
    final db = _db;
    final term = barcode ?? '%$search%';
    final conditions = barcode == null
        ? ["? = ''", 'p.name LIKE ?', 'p.sku LIKE ?', 'p.barcode LIKE ?']
        : ['p.barcode = ?'];
    final args = barcode == null ? [search, term, term, term] : [term];
    if ((barcode != null || search.isNotEmpty) && await _hasSharedCodes(db)) {
      final operator = barcode == null ? 'LIKE' : '=';
      conditions.add('''
        EXISTS (SELECT 1 FROM qsm_shared_product_codes c
                WHERE c.product_id = p.id AND c.code $operator ?)
      ''');
      args.add(term);
    }
    final rows = await db.rawQuery('''
      SELECT p.*, c.name AS category_name
      FROM products p LEFT JOIN categories c ON c.id = p.category_id
      WHERE p.active = 1 AND (${conditions.join(' OR ')})
      ORDER BY p.name COLLATE NOCASE
    ''', args);
    return rows.map(Product.fromMap).toList();
  }

  Future<Map<String, SharedProductCode>> sharedCodes() async {
    final db = _db;
    if (!await _hasSharedCodes(db)) return {};
    return {
      for (final row in await db.query('qsm_shared_product_codes'))
        row['code'] as String: (
          productId: row['product_id'] as String,
          unit: row['unit'] as String,
          stockFactor: (row['stock_factor'] as num).toDouble(),
        ),
    };
  }

  Future<bool> _hasSharedCodes(DatabaseExecutor db) async =>
      (await db.rawQuery('''
        SELECT 1 FROM sqlite_master WHERE type = 'table'
        AND name = 'qsm_shared_product_codes'
      ''')).isNotEmpty;

  Future<String> labelCode(String productId, QsmSession session) =>
      inTransaction(_db, (txn) async {
        await session.check('products.read', executor: txn);
        final product = (await txn.query('products',
                where: 'id = ? AND active = 1', whereArgs: [productId]))
            .singleOrNull;
        if (product == null)
          throw StateError('Article introuvable dans le catalogue actif.');
        final current = (product['barcode'] as String?)?.trim();
        if (current != null && current.isNotEmpty) {
          _checkCode128(current);
          await _checkCodeOwner(txn, current, productId);
          return current;
        }
        await session.check('products.manage', executor: txn);
        await _mobileCatalogueWrite(txn);
        final code =
            'QSM-${_uuid.v4().replaceAll('-', '').substring(0, 16).toUpperCase()}';
        await _checkCodeOwner(txn, code, productId);
        await txn.update('products', {'barcode': code, 'updated_at': utcNow()},
            where: 'id = ?', whereArgs: [productId]);
        await session.audit(
            txn, 'PRODUCT_BARCODE_ASSIGNED', 'product', productId,
            details: {'barcode': code});
        return code;
      });

  void _checkCode128(String code) {
    if (code.length > 48 || !RegExp(r'^[\x20-\x7E]+$').hasMatch(code)) {
      throw StateError(
          'Choisis un code imprimable en Code 128, de 48 caractères au maximum.');
    }
    Barcode.code128().verify(code);
  }

  Future<void> _checkCodeOwner(
      DatabaseExecutor db, String? code, String? id) async {
    if (code == null || code.isEmpty) return;
    final current = id ?? '';
    final rows = await db.query('products',
        columns: ['sku'],
        where:
            'id != ? AND (barcode = ? COLLATE NOCASE OR sku = ? COLLATE NOCASE)',
        whereArgs: [current, code, code],
        limit: 1);
    if (rows.isNotEmpty ||
        await _hasSharedCodes(db) &&
            (await db.query('qsm_shared_product_codes',
                    columns: ['code'],
                    where: 'product_id != ? AND code = ? COLLATE NOCASE',
                    whereArgs: [current, code],
                    limit: 1))
                .isNotEmpty) {
      throw StateError('Le code $code est déjà utilisé par un autre article.');
    }
  }

  Future<bool> _mobileCatalogueWrite(DatabaseExecutor db) async {
    final scope = await MobileStoreScope.of(db);
    if (scope == MobileStoreScope.guest) {
      throw StateError(
          'Modifie le catalogue commun sur le téléphone hôte, puis synchronise cet appareil.');
    }
    return scope == MobileStoreScope.host;
  }

  Future<List<Map<String, Object?>>> categories() async {
    // Tests and migrations can access a database at an older schema version
    // before it is reopened and upgraded. In those versions all categories
    // are active because the column does not exist yet.
    final columns = await _db.rawQuery('PRAGMA table_info(categories)');
    final supportsArchiving =
        columns.any((column) => column['name'] == 'active');
    return _db.query(
      'categories',
      where: supportsArchiving ? 'active = 1' : null,
      orderBy: 'name',
    );
  }

  Future<String> addCategory(String name, {String? skuPrefix}) async {
    final clean = name.trim();
    if (clean.isEmpty)
      throw ArgumentError('Le nom de la catégorie est obligatoire.');
    final id = _uuid.v4();
    await _db.insert('categories', {
      'id': id,
      'name': clean,
      if (skuPrefix != null && skuPrefix.isNotEmpty)
        'sku_prefix': skuPrefix.toUpperCase(),
      'created_at': DateTime.now().toIso8601String(),
    });
    return id;
  }

  Future<String?> getCategorySkuPrefix(String categoryId) async {
    final category = await _db.query('categories',
        columns: ['sku_prefix'], where: 'id = ?', whereArgs: [categoryId]);
    if (category.isEmpty) return null;
    return category.single['sku_prefix'] as String?;
  }

  Future<void> setCategorySkuPrefix(String categoryId, String prefix) async {
    final clean = prefix.trim().toUpperCase();
    if (clean.isEmpty) throw ArgumentError('Le préfixe ne peut pas être vide.');
    if (!RegExp(r'^[A-Z0-9]{2,6}$').hasMatch(clean))
      throw ArgumentError(
          'Le préfixe doit contenir 2 à 6 caractères alphanumériques.');
    await _db.update('categories', {'sku_prefix': clean},
        where: 'id = ?', whereArgs: [categoryId]);
  }

  Future<String> generateNextSku(String? categoryId) async {
    String prefix = 'PROD';
    if (categoryId != null) {
      final category = await _db.query('categories',
          columns: ['name', 'sku_prefix'],
          where: 'id = ?',
          whereArgs: [categoryId],
          limit: 1);
      if (category.isNotEmpty) {
        final configured = category.single['sku_prefix'] as String?;
        if (configured != null && configured.trim().isNotEmpty) {
          prefix = configured.trim().toUpperCase();
        } else {
          final name = (category.single['name'] as String?) ?? '';
          final normalized = name
              .toUpperCase()
              .replaceAll('À', 'A')
              .replaceAll('Â', 'A')
              .replaceAll('Ä', 'A')
              .replaceAll('Ç', 'C')
              .replaceAll('É', 'E')
              .replaceAll('È', 'E')
              .replaceAll('Ê', 'E')
              .replaceAll('Ë', 'E')
              .replaceAll('Î', 'I')
              .replaceAll('Ï', 'I')
              .replaceAll('Ô', 'O')
              .replaceAll('Ö', 'O')
              .replaceAll('Ù', 'U')
              .replaceAll('Û', 'U')
              .replaceAll('Ü', 'U')
              .replaceAll(RegExp(r'[^A-Z0-9]'), '');
          if (normalized.isNotEmpty) {
            prefix = normalized.substring(
                0, normalized.length < 4 ? normalized.length : 4);
          }
        }
      }
    }

    // Trouver le plus grand SKU avec ce préfixe
    final pattern = '^${RegExp.escape(prefix)}-([0-9]+)\$';
    final rows = await _db.query('products',
        columns: ['sku'], where: 'sku LIKE ?', whereArgs: ['$prefix-%']);

    int maxSequence = 0;
    for (final row in rows) {
      final sku = row['sku'] as String;
      final match = RegExp(pattern).firstMatch(sku);
      if (match != null) {
        final sequence = int.tryParse(match.group(1) ?? '');
        if (sequence != null && sequence > maxSequence) {
          maxSequence = sequence;
        }
      }
    }

    final nextSequence = maxSequence + 1;
    return '$prefix-${nextSequence.toString().padLeft(4, '0')}';
  }

  Future<void> save(
      {String? id,
      required String sku,
      String? barcode,
      required String name,
      String? categoryId,
      required String unit,
      required double purchasePrice,
      required double salePrice,
      ({double? wholesale, double? professional})? saleTariffs,
      required double minStock,
      String? description,
      Uint8List? imageBytes,
      bool removeImage = false,
      Map<String, String>? customFields}) async {
    final now = DateTime.now().toIso8601String();
    var resolvedSku = sku.trim();
    var resolvedBarcode = barcode?.trim() ?? '';
    if (id != null && (resolvedSku.isEmpty || resolvedBarcode.isEmpty)) {
      final existing = await _db.query('products',
          columns: ['sku', 'barcode'],
          where: 'id = ?',
          whereArgs: [id],
          limit: 1);
      if (existing.isNotEmpty) {
        if (resolvedSku.isEmpty) {
          resolvedSku = existing.single['sku'] as String? ?? '';
        }
        if (resolvedBarcode.isEmpty) {
          resolvedBarcode = existing.single['barcode'] as String? ?? '';
        }
      }
    }
    if (resolvedSku.isEmpty) resolvedSku = await generateNextSku(categoryId);
    if (resolvedBarcode.isEmpty) {
      resolvedBarcode =
          'QSM-${_uuid.v4().replaceAll('-', '').substring(0, 16).toUpperCase()}';
    }
    final values = <String, Object?>{
      'sku': resolvedSku,
      'barcode': resolvedBarcode,
      'name': name.trim(),
      'category_id': categoryId,
      'unit': unit,
      'purchase_price': purchasePrice,
      'sale_price': salePrice,
      if (saleTariffs != null) ...{
        'wholesale_price': saleTariffs.wholesale,
        'professional_price': saleTariffs.professional,
      },
      'min_stock': minStock,
      'description': description?.trim(),
      if (imageBytes != null) 'image_data': imageBytes,
      if (removeImage) 'image_data': null,
      'updated_at': now,
      'active': 1,
    };
    if (values['name'] == '') {
      throw ArgumentError('Le nom du produit est obligatoire.');
    }
    if ([
      purchasePrice,
      salePrice,
      minStock,
      saleTariffs?.wholesale,
      saleTariffs?.professional,
    ].whereType<double>().any((value) => !value.isFinite || value < 0)) {
      throw ArgumentError(
          'Les prix et le seuil doivent être des nombres positifs ou nuls et finis.');
    }
    if ((imageBytes?.length ?? 0) > 2 * 1024 * 1024) {
      throw ArgumentError('La photo du produit doit faire 2 Mo maximum.');
    }
    await inTransaction(_db, (txn) async {
      final hosted = await _mobileCatalogueWrite(txn);
      if (hosted) {
        await _checkCodeOwner(txn, values['barcode'] as String?, id);
        await _checkCodeOwner(txn, values['sku'] as String?, id);
      }
      final productId = id ?? _uuid.v4();
      if (id == null) {
        final created = productId;
        await txn.insert(
            'products',
            {
              ...values,
              'id': created,
              'created_at': now,
              if (hosted) 'server_id': created,
            },
            conflictAlgorithm: ConflictAlgorithm.abort);
      } else {
        if (hosted &&
            (await txn.query('products',
                    columns: ['id'],
                    where: 'id = ? AND unit != ?',
                    whereArgs: [id, unit]))
                .isNotEmpty) {
          throw StateError(
              'Crée une nouvelle référence pour changer l’unité d’un article partagé.');
        }
        final usesStockUnit = await txn.rawQuery('''
          SELECT 1 FROM products p WHERE p.id = ? AND p.unit != ? AND (
            EXISTS (SELECT 1 FROM product_unit_conversions u WHERE u.product_id = p.id)
            OR EXISTS (SELECT 1 FROM stock_movements m WHERE m.product_id = p.id)
            OR EXISTS (SELECT 1 FROM sales_document_lines s WHERE s.product_id = p.id)
            OR EXISTS (SELECT 1 FROM purchase_order_lines o WHERE o.product_id = p.id)
          )
        ''', [id, unit]);
        if (usesStockUnit.isNotEmpty) {
          throw StateError(
              'L’unité de stock est déjà utilisée par des conversions, des mouvements ou des documents.');
        }
        await txn.update('products', values, where: 'id = ?', whereArgs: [id]);
      }
      if (customFields != null) {
        await ActivityConfigurationRepository.saveFieldValues(
            txn, productId, customFields);
      }
    });
  }

  Future<void> archive(String id) => inTransaction(_db, (txn) async {
        if (await _mobileCatalogueWrite(txn)) {
          throw StateError(
              'La référence reste accessible tant que le magasin de ce téléphone utilise son journal.');
        }
        await txn.update('products', {'active': 0, 'updated_at': utcNow()},
            where: 'id = ?', whereArgs: [id]);
      });
}
