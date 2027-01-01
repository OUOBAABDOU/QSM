import 'dart:convert';

import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import 'experience_repository.dart';
import 'mobile_store_scope.dart';
import 'operation_transaction.dart';
import 'security_repository.dart';

class ConfigCategory {
  const ConfigCategory(this.id, this.name, {this.active = true});
  final String id, name;
  final bool active;
}

class ConfigUnit {
  const ConfigUnit(this.original, this.name, {this.active = true});
  final String original, name;
  final bool active;
}

class ProductField {
  const ProductField(this.id, this.name, this.kind, {this.active = true});
  final String id, name, kind;
  final bool active;
}

class ActivityConfiguration {
  const ActivityConfiguration({
    required this.version,
    required this.activity,
    required this.categories,
    required this.units,
    required this.fields,
    this.advancedAccess = false,
    this.enabledModules = const {},
  });
  final int version;
  final ActivityProfile activity;
  final List<ConfigCategory> categories;
  final List<ConfigUnit> units;
  final List<ProductField> fields;
  final bool advancedAccess;
  final Set<String> enabledModules;
}

List<String> suggestedUnits(ActivityProfile activity) => switch (activity) {
      ActivityProfile.hardware => ['pièce', 'carton', 'm', 'kg'],
      ActivityProfile.clothing => ['pièce', 'paquet'],
      ActivityProfile.food => ['pièce', 'kg', 'litre'],
      ActivityProfile.maquis => [
          'portion',
          'assiette',
          'brochette',
          'plat',
          'bouteille',
          'canette',
          'casier',
          'carton',
          'verre',
          'litre',
        ],
      _ => ['pièce', 'carton'],
    };

String normalizedConfigName(String name) =>
    name.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();

class ActivityConfigurationRepository {
  ActivityConfigurationRepository(this.session);
  final QsmSession session;
  Database get db => session.repository.db;
  static const _versionKey = 'activity_configuration_version';
  static const _profileKey = 'usms_installation_profile';

  Future<ActivityConfiguration> load() async {
    await session.check('settings.manage');
    return db.transaction((txn) async {
      final settings = {
        for (final row in await txn.query('qsm_settings'))
          row['key'] as String: row['value'] as String,
      };
      final profile = settings[_profileKey];
      final installation = profile == null
          ? const InstallationProfile()
          : InstallationProfile.fromJson(
              jsonDecode(profile) as Map<String, dynamic>);
      final activity =
          profile == null ? ActivityProfile.general : installation.activity;
      return ActivityConfiguration(
        version: int.tryParse(settings[_versionKey] ?? '') ?? 0,
        activity: activity,
        advancedAccess: installation.advancedAccess,
        enabledModules: installation.enabledModules,
        categories: [
          for (final r in await txn.query('categories', orderBy: 'name'))
            ConfigCategory(r['id'] as String, r['name'] as String,
                active: r['active'] == 1),
        ],
        units: [
          for (final r in await txn.query('activity_units', orderBy: 'name'))
            ConfigUnit(r['name'] as String, r['name'] as String,
                active: r['active'] == 1),
        ],
        fields: [
          for (final r
              in await txn.query('product_field_definitions', orderBy: 'name'))
            ProductField(
                r['id'] as String, r['name'] as String, r['kind'] as String,
                active: r['active'] == 1),
        ],
      );
    });
  }

  Future<void> save(ActivityConfiguration draft) => db.transaction((txn) async {
        await session.check('settings.manage', executor: txn);
        await session.check('products.manage', executor: txn);
        if (await MobileStoreScope.of(txn) != MobileStoreScope.standalone) {
          throw StateError(
              'Configure le catalogue sur une installation locale autonome.');
        }
        final version = (await txn.query('qsm_settings',
                where: 'key = ?', whereArgs: [_versionKey]))
            .singleOrNull;
        if ((int.tryParse(version?['value'] as String? ?? '') ?? 0) !=
            draft.version) {
          throw StateError(
              'La configuration a changé. Recharge-la avant de valider.');
        }
        _validateNames(draft.categories.map((c) => c.name), 'catégorie');
        _validateNames(draft.units.map((u) => u.name), 'unité');
        _validateNames(draft.fields.map((f) => f.name), 'champ');
        if (!draft.units.any((u) => u.active)) {
          throw ArgumentError('Conserver au moins une unité active.');
        }
        if (draft.fields.any((f) => !{'text', 'number'}.contains(f.kind))) {
          throw ArgumentError('Type de champ invalide.');
        }
        for (final category in draft.categories) {
          final existing = (await txn.query('categories',
                  where: 'id = ?', whereArgs: [category.id]))
              .singleOrNull;
          final values = {
            'name': category.name.trim(),
            'active': category.active ? 1 : 0
          };
          if (existing == null) {
            await txn.insert('categories', {
              'id': category.id,
              ...values,
              'created_at': utcNow(),
            });
          } else {
            await txn.update('categories', values,
                where: 'id = ?', whereArgs: [category.id]);
          }
        }
        for (final unit in draft.units) {
          final existing = (await txn.query('activity_units',
                  where: 'name = ?', whereArgs: [unit.original]))
              .singleOrNull;
          if (existing != null &&
              (unit.name != unit.original || !unit.active)) {
            final used = await txn.rawQuery('''
          SELECT 1 FROM products WHERE unit = ? COLLATE NOCASE
          UNION ALL SELECT 1 FROM product_unit_conversions WHERE name = ? COLLATE NOCASE
          LIMIT 1
        ''', [unit.original, unit.original]);
            if (used.isNotEmpty) {
              throw StateError(
                  'L’unité « ${unit.original} » est utilisée et doit être conservée.');
            }
          }
          if (existing == null) {
            await txn.insert('activity_units',
                {'name': unit.name.trim(), 'active': unit.active ? 1 : 0});
          } else {
            await txn.update('activity_units',
                {'name': unit.name.trim(), 'active': unit.active ? 1 : 0},
                where: 'name = ?', whereArgs: [unit.original]);
          }
        }
        for (final field in draft.fields) {
          final existing = (await txn.query('product_field_definitions',
                  where: 'id = ?', whereArgs: [field.id]))
              .singleOrNull;
          if (existing != null && existing['kind'] != field.kind) {
            throw StateError(
                'Le type d’un champ existant ne peut pas être modifié.');
          }
          final values = {
            'name': field.name.trim(),
            'kind': field.kind,
            'active': field.active ? 1 : 0
          };
          if (existing == null) {
            await txn.insert(
                'product_field_definitions', {'id': field.id, ...values});
          } else {
            await txn.update('product_field_definitions', values,
                where: 'id = ?', whereArgs: [field.id]);
          }
        }
        final row = (await txn.query('qsm_settings',
                where: 'key = ?', whereArgs: [_profileKey]))
            .singleOrNull;
        final profile = row == null
            ? const InstallationProfile()
            : InstallationProfile.fromJson(
                jsonDecode(row['value'] as String) as Map<String, dynamic>);
        final updated = {
          ...profile.toJson(),
          'activity': draft.activity.name,
          'advancedAccess': draft.advancedAccess,
          'modules': draft.enabledModules.toList()..sort(),
        };
        await txn.insert(
            'qsm_settings', {'key': _profileKey, 'value': jsonEncode(updated)},
            conflictAlgorithm: ConflictAlgorithm.replace);
        await txn.insert('qsm_settings',
            {'key': _versionKey, 'value': '${draft.version + 1}'},
            conflictAlgorithm: ConflictAlgorithm.replace);
        await txn.delete('qsm_settings',
            where: 'key = ?', whereArgs: ['activity_configuration_pending']);
        await session.audit(
            txn, 'ACTIVITY_CONFIGURATION_VALIDATED', 'settings', null,
            details: {
              'version': draft.version + 1,
              'activity': draft.activity.name
            });
      });

  static void _validateNames(Iterable<String> names, String label) {
    final seen = <String>{};
    for (final name in names) {
      final key = normalizedConfigName(name);
      if (key.isEmpty || !seen.add(key)) {
        throw ArgumentError('Nom vide ou doublon de $label : $name');
      }
    }
  }

  static Future<List<ProductField>> productFields(DatabaseExecutor db) async =>
      [
        for (final r in await db.query('product_field_definitions',
            where: 'active = 1', orderBy: 'name'))
          ProductField(
              r['id'] as String, r['name'] as String, r['kind'] as String)
      ];

  static Future<Map<String, String>> fieldValues(
          DatabaseExecutor db, String productId) async =>
      {
        for (final r in await db.query('product_field_values',
            where: 'product_id = ?', whereArgs: [productId]))
          r['field_id'] as String: r['value'] as String
      };

  static Future<void> saveFieldValues(
      DatabaseExecutor db, String productId, Map<String, String> values) async {
    final definitions = {for (final f in await productFields(db)) f.id: f};
    for (final entry in values.entries) {
      final field = definitions[entry.key];
      if (field == null) {
        throw StateError('Un champ a été archivé. Rouvre la fiche.');
      }
      final value = entry.value.trim();
      if (value.length > 500 ||
          (field.kind == 'number' &&
              value.isNotEmpty &&
              !(double.tryParse(value.replaceAll(',', '.'))?.isFinite ??
                  false))) {
        throw ArgumentError('Valeur invalide pour ${field.name}.');
      }
      if (value.isEmpty) {
        await db.delete('product_field_values',
            where: 'product_id = ? AND field_id = ?',
            whereArgs: [productId, entry.key]);
      } else {
        await db.insert('product_field_values',
            {'product_id': productId, 'field_id': entry.key, 'value': value},
            conflictAlgorithm: ConflictAlgorithm.replace);
      }
    }
  }
}

String newConfigurationId() => const Uuid().v4();
