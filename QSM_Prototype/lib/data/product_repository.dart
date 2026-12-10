import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';
import 'app_database.dart';
import '../models/product.dart';
import 'operation_transaction.dart';

class ProductRepository {
  ProductRepository({DatabaseExecutor? executor}) : _executor = executor;

  final DatabaseExecutor? _executor;
  final _uuid = const Uuid();
  DatabaseExecutor get _db => _executor ?? AppDatabase.instance.db;

  Future<List<Product>> list({String search = '', String? barcode}) async {
    final match = barcode == null
        ? "(? = '' OR p.name LIKE ? OR p.sku LIKE ? OR p.barcode LIKE ?)"
        : 'p.barcode = ?';
    final rows = await _db.rawQuery(
        '''
      SELECT p.*, c.name AS category_name
      FROM products p LEFT JOIN categories c ON c.id = p.category_id
      WHERE p.active = 1 AND $match
      ORDER BY p.name COLLATE NOCASE
    ''',
        barcode == null
            ? [search, '%$search%', '%$search%', '%$search%']
            : [barcode]);
    return rows.map(Product.fromMap).toList();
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
    if (id == null) {
      values['id'] = _uuid.v4();
      values['created_at'] = now;
      await _db.insert('products', values,
          conflictAlgorithm: ConflictAlgorithm.abort);
    } else {
      await inTransaction(_db, (txn) async {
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
      });
    }
  }

  Future<void> archive(String id) => _db.update(
        'products',
        {'active': 0, 'updated_at': DateTime.now().toIso8601String()},
        where: 'id = ?',
        whereArgs: [id],
      );
}
