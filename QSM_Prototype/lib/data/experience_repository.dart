import 'dart:convert';

import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../models/commercial_document.dart';
import 'operation_transaction.dart';
import 'security_repository.dart';

enum InterfaceMode { simplified, advanced }

enum ActivityProfile {
  general,
  hardware,
  retail,
  clothing,
  food,
  services,
  maquis,
}

String activityLabel(ActivityProfile profile) => switch (profile) {
      ActivityProfile.general => 'Activité générale',
      ActivityProfile.hardware => 'Quincaillerie et BTP',
      ActivityProfile.retail => 'Commerce de détail',
      ActivityProfile.clothing => 'Habillement',
      ActivityProfile.food => 'Alimentation',
      ActivityProfile.services => 'Services',
      ActivityProfile.maquis => 'Maquis – boissons et restauration',
    };

List<String> suggestedCategories(ActivityProfile profile) => switch (profile) {
      ActivityProfile.hardware => [
          'Outillage',
          'Matériaux',
          'Plomberie',
          'Électricité'
        ],
      ActivityProfile.retail => ['Épicerie', 'Hygiène', 'Boissons'],
      ActivityProfile.clothing => ['Vêtements', 'Chaussures', 'Accessoires'],
      ActivityProfile.food => ['Alimentation', 'Boissons', 'Ingrédients'],
      ActivityProfile.services => ['Prestations', 'Consommables'],
      ActivityProfile.maquis => [
          'Plats préparés',
          'Grillades',
          'Accompagnements',
          'Petite restauration',
          'Boissons gazeuses',
          'Eaux',
          'Jus et boissons énergisantes',
          'Bières',
          'Vins',
          'Spiritueux',
          'Boissons chaudes',
        ],
      ActivityProfile.general => const [],
    };

class InstallationProfile {
  const InstallationProfile({
    this.activity = ActivityProfile.general,
    this.language = 'fr',
    this.enabledModules = const {},
    this.advancedAccess = false,
  });

  static const optionalModules = {'sites', 'deliveries', 'advanced-stock'};
  final ActivityProfile activity;
  final String language;
  final Set<String> enabledModules;
  final bool advancedAccess;

  factory InstallationProfile.fromJson(Map<String, dynamic> json) =>
      InstallationProfile(
        activity: ActivityProfile.values.firstWhere(
          (value) => value.name == json['activity'],
          orElse: () => ActivityProfile.general,
        ),
        language: json['language'] == 'en' ? 'en' : 'fr',
        advancedAccess: json['advancedAccess'] == true,
        enabledModules: json['modules'] is List
            ? Set<String>.from(json['modules'] as List)
                .intersection(optionalModules)
            : const {},
      );

  Map<String, Object?> toJson() => {
        'activity': activity.name,
        'language': language,
        'advancedAccess': advancedAccess,
        'modules': enabledModules.toList()..sort(),
      };
}

/// Installation settings and per-user display preferences share the existing
/// database. Changing the interface never changes business records or rights.
class ExperienceRepository {
  ExperienceRepository(this.session);
  final QsmSession session;
  Database get _db => session.repository.db;
  static const _profileKey = 'usms_installation_profile';
  String get _modeKey => 'commerce_beta_interface_mode_${session.userId}';

  Future<InstallationProfile> profile() async {
    final rows = await _db
        .query('qsm_settings', where: 'key = ?', whereArgs: [_profileKey]);
    return rows.isEmpty
        ? const InstallationProfile()
        : InstallationProfile.fromJson(
            jsonDecode(rows.single['value'] as String) as Map<String, dynamic>);
  }

  Future<InterfaceMode> mode() async {
    if (!session.can('settings.manage') || !(await profile()).advancedAccess) {
      return InterfaceMode.simplified;
    }
    final rows = await _db
        .query('qsm_settings', where: 'key = ?', whereArgs: [_modeKey]);
    // Commerce starts in simplified mode. An explicit choice of advanced
    // mode remains available for existing records that need it.
    return rows.isNotEmpty && rows.single['value'] == 'advanced'
        ? InterfaceMode.advanced
        : InterfaceMode.simplified;
  }

  Future<void> saveMode(InterfaceMode mode) => _db.transaction((txn) async {
        await session.repository.requireActive(session, executor: txn);
        if (mode == InterfaceMode.advanced) {
          await session.check('settings.manage', executor: txn);
          final rows = await txn.query('qsm_settings',
              where: 'key = ?', whereArgs: [_profileKey]);
          if (rows.isEmpty ||
              !InstallationProfile.fromJson(
                      jsonDecode(rows.single['value'] as String)
                          as Map<String, dynamic>)
                  .advancedAccess) {
            throw StateError('Accès aux fonctions avancées désactivé.');
          }
        }
        await txn.insert('qsm_settings', {'key': _modeKey, 'value': mode.name},
            conflictAlgorithm: ConflictAlgorithm.replace);
        await session.audit(txn, 'INTERFACE_MODE_CHANGED', 'settings', null,
            details: {'mode': mode.name});
      });

  Future<void> saveProfile(InstallationProfile profile) =>
      _db.transaction((txn) async {
        await session.check('settings.manage', executor: txn);
        _validateProfile(profile);
        final previous = await txn
            .query('qsm_settings', where: 'key = ?', whereArgs: [_profileKey]);
        final wasAdvanced = previous.isNotEmpty &&
            InstallationProfile.fromJson(
                    jsonDecode(previous.single['value'] as String)
                        as Map<String, dynamic>)
                .advancedAccess;
        if (wasAdvanced != profile.advancedAccess) {
          // Every user returns to Commerce when access is changed. Old display
          // preferences must not silently reopen the advanced interface.
          await txn.update(
              'qsm_settings', {'value': InterfaceMode.simplified.name},
              where: 'key GLOB ?',
              whereArgs: ['commerce_beta_interface_mode_*']);
        }
        await txn.insert('qsm_settings',
            {'key': _profileKey, 'value': jsonEncode(profile.toJson())},
            conflictAlgorithm: ConflictAlgorithm.replace);
        await session.audit(
            txn, 'INSTALLATION_PROFILE_CHANGED', 'settings', null,
            details: profile.toJson());
      });

  void _validateProfile(InstallationProfile profile) {
    if (!{'fr', 'en'}.contains(profile.language) ||
        !InstallationProfile.optionalModules
            .containsAll(profile.enabledModules)) {
      throw ArgumentError('Profil d’activité invalide.');
    }
  }

  Future<void> initialize({
    required String businessName,
    required String currency,
    required InstallationProfile profile,
  }) =>
      _db.transaction((txn) async {
        await session.check('settings.manage', executor: txn);
        await session.check('products.manage', executor: txn);
        final code = currency.trim().toUpperCase();
        if (businessName.trim().isEmpty ||
            !RegExp(r'^[A-Z]{3}$').hasMatch(code)) {
          throw ArgumentError('Nom du commerce et devise valides requis.');
        }
        _validateProfile(profile);
        final existing = await txn.query('qsm_settings',
            where: 'key = ?', whereArgs: ['commercial_document_identity']);
        if (existing.isNotEmpty) {
          throw StateError('Cette activité est déjà configurée.');
        }
        await txn.insert('qsm_settings', {
          'key': 'commercial_document_identity',
          'value': jsonEncode(
              BusinessIdentity(name: businessName.trim(), currency: code)
                  .toJson()),
        });
        await txn.insert('qsm_settings',
            {'key': _profileKey, 'value': jsonEncode(profile.toJson())},
            conflictAlgorithm: ConflictAlgorithm.replace);
        await txn.insert('qsm_settings',
            {'key': 'activity_configuration_pending', 'value': '1'},
            conflictAlgorithm: ConflictAlgorithm.replace);
        await txn.insert('qsm_settings',
            {'key': _modeKey, 'value': InterfaceMode.simplified.name},
            conflictAlgorithm: ConflictAlgorithm.replace);
        for (final name in suggestedCategories(profile.activity)) {
          final existing = await txn.query('categories',
              columns: ['id'],
              where: 'name = ? COLLATE NOCASE',
              whereArgs: [name]);
          if (existing.isEmpty) {
            await txn.insert('categories', {
              'id': const Uuid().v4(),
              'name': name,
              'created_at': utcNow(),
            });
          }
        }
        await session.audit(txn, 'BUSINESS_SETUP_COMPLETED', 'settings', null);
      });
}
