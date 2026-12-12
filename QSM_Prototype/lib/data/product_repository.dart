import 'package:pdf/widgets.dart' show Barcode;
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';
import 'app_database.dart';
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

  Future<List<Map<String, Object?>>> categories() =>
      _db.query('categories', orderBy: 'name');

  Future<String> addCategory(String name) async {
    final clean = name.trim();
    if (clean.isEmpty)
      throw ArgumentError('Le nom de la catégorie est obligatoire.');
    final id = _uuid.v4();
    await _db.insert('categories', {
      'id': id,
      'name': clean,
      'created_at': DateTime.now().toIso8601String(),
    });
    return id;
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
      String? description}) async {
    final now = DateTime.now().toIso8601String();
    final values = <String, Object?>{
      'sku': sku.trim(),
      'barcode': barcode?.trim().isEmpty == true ? null : barcode?.trim(),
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
      'updated_at': now,
      'active': 1,
    };
    if (values['sku'] == '' || values['name'] == '') {
      throw ArgumentError(
          'La référence et le nom du produit sont obligatoires.');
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
    await inTransaction(_db, (txn) async {
      final hosted = await _mobileCatalogueWrite(txn);
      if (hosted) {
        await _checkCodeOwner(txn, values['barcode'] as String?, id);
        await _checkCodeOwner(txn, values['sku'] as String?, id);
      }
      if (id == null) {
        final created = _uuid.v4();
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
