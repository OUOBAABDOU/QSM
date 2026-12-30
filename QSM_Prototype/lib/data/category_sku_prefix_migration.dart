import 'package:sqflite/sqflite.dart';

/// Migration pour ajouter le préfixe SKU aux catégories
/// Version 34
Future<void> migrateToV34(DatabaseExecutor db) async {
  // Vérifier si la colonne existe déjà
  final columns = await db.rawQuery('PRAGMA table_info(categories)');
  final hasSkuPrefix = columns.any((col) => col['name'] == 'sku_prefix');

  if (!hasSkuPrefix) {
    await db.execute('ALTER TABLE categories ADD COLUMN sku_prefix TEXT');
  }

  // Ajouter des préfixes par défaut pour les catégories existantes
  final categories = await db.query('categories', columns: ['id', 'name']);

  final defaultPrefixes = {
    'Ciment et liants': 'CIM',
    'Fer et acier': 'FER',
    'Plomberie': 'PLB',
    'Électricité': 'ELEC',
    'Outillage': 'OUT',
    'Peinture': 'PEINT',
    'Divers': 'DIV',
  };

  for (final cat in categories) {
    final name = cat['name'] as String;
    final id = cat['id'] as String;
    final prefix = defaultPrefixes[name];

    if (prefix != null) {
      await db.update(
        'categories',
        {'sku_prefix': prefix},
        where: 'id = ?',
        whereArgs: [id],
      );
    }
  }
}
