import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';
import 'app_database.dart';
import '../models/product.dart';

class ProductRepository {
  final _uuid = const Uuid();
  Database get _db => AppDatabase.instance.db;

  Future<List<Product>> list({String search = ''}) async {
    final rows = await _db.rawQuery('''
      SELECT p.*, c.name AS category_name
      FROM products p LEFT JOIN categories c ON c.id = p.category_id
      WHERE p.active = 1 AND (? = '' OR p.name LIKE ? OR p.sku LIKE ? OR p.barcode LIKE ?)
      ORDER BY p.name COLLATE NOCASE
    ''', [search, '%$search%', '%$search%', '%$search%']);
    return rows.map(Product.fromMap).toList();
  }

  Future<List<Map<String, Object?>>> categories() =>
      _db.query('categories', orderBy: 'name');

  Future<void> addCategory(String name) async {
    final clean = name.trim();
    if (clean.isEmpty)
      throw ArgumentError('Le nom de la catégorie est obligatoire.');
    await _db.insert('categories', {
      'id': _uuid.v4(),
      'name': clean,
      'created_at': DateTime.now().toIso8601String(),
    });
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
      'min_stock': minStock,
      'description': description?.trim(),
      'updated_at': now,
      'active': 1,
    };
    if (values['sku'] == '' || values['name'] == '') {
      throw ArgumentError(
          'La référence et le nom du produit sont obligatoires.');
    }
    if ([purchasePrice, salePrice, minStock]
        .any((value) => !value.isFinite || value < 0)) {
      throw ArgumentError(
          'Les prix et le seuil doivent être des nombres positifs ou nuls et finis.');
    }
    if (id == null) {
      values['id'] = _uuid.v4();
      values['created_at'] = now;
      await _db.insert('products', values,
          conflictAlgorithm: ConflictAlgorithm.abort);
    } else {
      await _db.update('products', values, where: 'id = ?', whereArgs: [id]);
    }
  }

  Future<void> archive(String id) => _db.update(
        'products',
        {'active': 0, 'updated_at': DateTime.now().toIso8601String()},
        where: 'id = ?',
        whereArgs: [id],
      );
}
