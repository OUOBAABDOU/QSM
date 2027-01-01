import 'dart:io';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:sqflite/sqflite.dart';

import '../data/operation_transaction.dart';
import '../data/security_repository.dart';
import '../data/currency_settings.dart';
import '../data/commercial_document_repository.dart';
import '../data/local_backup_repository.dart';
import '../data/store_offline_migration.dart';
import '../imports/import_model.dart';
import '../imports/import_repository.dart';
import '../models/commercial_document.dart';
import '../widgets/password_field.dart';
import '../widgets/save_dialog.dart';
import '../widgets/workflow_widgets.dart';
import 'audit_log_screen.dart';
import 'experience_settings_screen.dart';
import 'import_screen.dart';
import 'local_backup_screen.dart';
import 'mobile_host_screen.dart';
import 'store_control_screen.dart';
import 'store_devices_screen.dart';
import 'activity_configuration_screen.dart';
import 'privacy_rules_screen.dart';

class AdminScreen extends StatelessWidget {
  const AdminScreen(
      {super.key,
      required this.session,
      this.onRestoreBackup,
      this.advancedAccess = false});
  final QsmSession session;
  final bool advancedAccess;
  final Future<void> Function(PreparedLocalBackup)? onRestoreBackup;

  SecurityRepository get _security => session.repository;

  @override
  Widget build(BuildContext context) =>
      WorkflowPage<(List<DatabaseRow>, List<DatabaseRow>)>(
        title: 'Administration locale',
        load: () => (
          session.can('users.manage')
              ? _security.users(session)
              : Future.value(<DatabaseRow>[]),
          session.can('users.manage')
              ? _security.activeSessions(session)
              : Future.value(<DatabaseRow>[]),
        ).wait,
        content: (context, data, reload) {
          final (users, activeSessions) = data;
          final restore = onRestoreBackup;
          return workflowList([
            workflowAction(
                'Confidentialité et règles d’usage',
                Icons.privacy_tip_outlined,
                () => Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => const PrivacyRulesScreen()))),
            workflowAction('Mon compte', Icons.account_circle_outlined,
                () => _manageOwnAccount(context, reload)),
            if (session.can('users.manage'))
              workflowAction('Nouveau compte', Icons.person_add_outlined,
                  () => _employee(context, reload)),
            if (session.can('users.manage'))
              workflowAction('Sessions actives', Icons.devices_other_outlined,
                  () => _viewActiveSessions(context, reload)),
            if (session.can('roles.manage'))
              workflowAction(
                  'Permissions des rôles',
                  Icons.admin_panel_settings_outlined,
                  () => Navigator.of(context).push(MaterialPageRoute<void>(
                      builder: (_) => _RoleScreen(session: session)))),
            if (session.can('settings.manage'))
              workflowAction(
                  'Configuration de l’activité',
                  Icons.tune,
                  () => Navigator.of(context).push(MaterialPageRoute<void>(
                        builder: (_) =>
                            ActivityConfigurationScreen(session: session),
                      ))),
            if (session.can('settings.manage'))
              workflowAction(
                  'Interface et modules',
                  Icons.storefront_outlined,
                  () => Navigator.of(context).push(MaterialPageRoute<void>(
                        builder: (_) =>
                            ExperienceSettingsScreen(session: session),
                      ))),
            if (advancedAccess && session.can('settings.manage'))
              workflowAction('Seuils d’approbation', Icons.settings_outlined,
                  () => _settings(context, reload)),
            if (session.can('settings.manage'))
              workflowAction('Identité commerciale', Icons.storefront_outlined,
                  () => _businessIdentity(context)),
            if (session.can('settings.manage'))
              workflowAction(
                'Appareils du magasin',
                Icons.devices_outlined,
                () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => StoreDevicesScreen(session: session),
                )),
              ),
            if (advancedAccess &&
                Platform.isAndroid &&
                session.can('settings.manage'))
              workflowAction(
                  'Téléphone hôte',
                  Icons.wifi_tethering,
                  () => Navigator.of(context).push(MaterialPageRoute<void>(
                        builder: (_) => MobileHostScreen(session: session),
                      ))),
            if (advancedAccess && session.can(manageStoreSyncPermission))
              workflowAction(
                  'Synchronisation du magasin',
                  Icons.sync_problem_outlined,
                  () => Navigator.of(context).push(MaterialPageRoute<void>(
                        builder: (_) => StoreControlScreen(session: session),
                      ))),
            if (ImportKind.values.any(ImportRepository(session).canImport))
              workflowAction('Importer des données', Icons.upload_file_outlined,
                  () async {
                await Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => ImportScreen(session: session),
                ));
                if (context.mounted) reload();
              }),
            if (restore != null && session.can('backup.manage'))
              workflowAction(
                'Sauvegardes locales',
                Icons.save_outlined,
                () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => LocalBackupScreen(
                    repository: LocalBackupRepository(session),
                    restore: restore,
                  ),
                )),
              ),
            if (session.can('audit.read'))
              workflowAction(
                  'Journal d’audit détaillé',
                  Icons.fact_check_outlined,
                  () => Navigator.of(context).push(MaterialPageRoute<void>(
                        builder: (_) => AuditLogScreen(session: session),
                      ))),
            if (session.can('audit.read'))
              workflowAction('Vérifier l’intégrité du journal',
                  Icons.verified_outlined, () => _verifyJournal(context)),
          ], [
            if (activeSessions.isNotEmpty) ...[
              const Divider(),
              Text('Sessions actives (${activeSessions.length})',
                  style: Theme.of(context).textTheme.titleMedium),
              for (final s in activeSessions)
                ListTile(
                  leading: const Icon(Icons.smartphone),
                  title: Text(s['display_name'] as String),
                  subtitle: Text([
                    s['username'],
                    s['device_label'],
                    s['platform'],
                    _formatDate(s['created_at'] as String),
                  ].whereType<String>().join(' · ')),
                  trailing: s['token_hash'] == sha256Text(session.token)
                      ? const Icon(Icons.circle, size: 8, color: Colors.green)
                      : IconButton(
                          icon: const Icon(Icons.logout),
                          tooltip: 'Révoquer cette session',
                          onPressed: () => _revokeSession(context, s, reload),
                        ),
                ),
            ],
            const Divider(),
            Text('Comptes utilisateurs',
                style: Theme.of(context).textTheme.titleMedium),
            for (final user in users)
              ListTile(
                title: Text(user['display_name'] as String),
                subtitle: Text("${user['username']} · ${user['role']}"),
                trailing:
                    user['role_code'] == 'OWNER' || user['id'] == session.userId
                        ? null
                        : Switch(
                            value: user['is_active'] == 1,
                            onChanged: (active) =>
                                _setActive(context, user, active, reload)),
              ),
          ]);
        },
      );

  Future<void> _verifyJournal(BuildContext context) async {
    try {
      final result = await _security.verifyAudit(session);
      if (!context.mounted) return;
      await workflowDetails(context, 'Intégrité du journal', [
        Text(result.invalidEvent == null
            ? 'Chaîne locale valide · ${result.checked} événement(s) contrôlé(s).'
            : 'Incohérence à l’événement ${result.invalidEvent} après ${result.checked} événement(s) validé(s).'),
      ]);
    } catch (error) {
      workflowError(context, error);
    }
  }

  Future<void> _businessIdentity(BuildContext context) async {
    final repository = CommercialDocumentRepository(session);
    try {
      final identity = await repository.settings();
      if (!context.mounted) return;
      var name = identity.name;
      var address = identity.address;
      var phone = identity.phone;
      var email = identity.email;
      var taxId = identity.taxId;
      var currency = identity.currency;
      var logoBase64 = identity.logoBase64;
      await workflowForm(
          context,
          'Identité commerciale',
          [
            workflowText('Nom de l’entreprise', (value) => name = value,
                initial: name, required: true),
            workflowText('Adresse', (value) => address = value,
                initial: address),
            workflowText('Téléphone', (value) => phone = value, initial: phone),
            workflowText('E-mail', (value) => email = value, initial: email),
            workflowText('Numéro IFU', (value) => taxId = value,
                initial: taxId),
            workflowText('Devise des documents (XOF, par exemple)',
                (value) => currency = value.toUpperCase(),
                initial: currency, required: true),
            StatefulBuilder(builder: (context, updateLogo) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    if (logoBase64.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(right: 12),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: Image.memory(
                            base64Decode(logoBase64),
                            width: 52,
                            height: 52,
                            fit: BoxFit.contain,
                            errorBuilder: (_, __, ___) => const Icon(
                                Icons.broken_image_outlined),
                          ),
                        ),
                      )
                    else
                      const Padding(
                        padding: EdgeInsets.only(right: 12),
                        child: Icon(Icons.storefront_outlined, size: 36),
                      ),
                    Expanded(
                      child: Text(logoBase64.isEmpty
                          ? 'Aucun logo sélectionné'
                          : 'Logo de la boutique'),
                    ),
                    TextButton.icon(
                      onPressed: () async {
                        final result = await FilePicker.pickFiles(
                          type: FileType.custom,
                          allowedExtensions: ['png', 'jpg', 'jpeg'],
                        );
                        if (result.isEmpty) return;
                        final bytes = await result.single.readAsBytes();
                        if (bytes.length > 1024 * 1024) {
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                  content: Text(
                                      'Choisis un logo de 1 Mo maximum.')),
                            );
                          }
                          return;
                        }
                        final isPng = bytes.length >= 8 &&
                            bytes[0] == 0x89 &&
                            bytes[1] == 0x50 &&
                            bytes[2] == 0x4e &&
                            bytes[3] == 0x47;
                        final isJpeg = bytes.length >= 3 &&
                            bytes[0] == 0xff &&
                            bytes[1] == 0xd8 &&
                            bytes[2] == 0xff;
                        if (!isPng && !isJpeg) {
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                  content: Text(
                                      'Le logo doit être une image PNG ou JPEG.')),
                            );
                          }
                          return;
                        }
                        updateLogo(() => logoBase64 = base64Encode(bytes));
                      },
                      icon: const Icon(Icons.upload_file_outlined),
                      label: const Text('Choisir'),
                    ),
                    if (logoBase64.isNotEmpty)
                      IconButton(
                        tooltip: 'Retirer le logo',
                        onPressed: () => updateLogo(() => logoBase64 = ''),
                        icon: const Icon(Icons.delete_outline),
                      ),
                  ]),
                ],
              );
            }),
          ],
          () => repository.saveSettings(BusinessIdentity(
                name: name,
                address: address,
                phone: phone,
                email: email,
                taxId: taxId,
                currency: currency,
                logoBase64: logoBase64,
              )));
    } catch (error) {
      workflowError(context, error);
    }
  }

  Future<void> _employee(BuildContext context, VoidCallback reload) async {
    try {
      await session.check('users.manage');
      final roles = rowOptions(
          await _security.db
              .query('qsm_roles', where: "code != 'OWNER'", orderBy: 'label'),
          (row) => row['label'] as String);
      if (!context.mounted) return;
      var name = '', password = '', role = 'VIEWER';
      if (await workflowForm(
          context,
          'Nouveau compte',
          [
            workflowText('Nom affiché', (value) => name = value,
                required: true),
            workflowSelect('Rôle', roles, (value) => role = value!,
                initial: role),
            QsmPasswordField(
                validator: requiredText,
                labelText: 'Mot de passe du compte',
                onSaved: (value) => password = value!),
          ],
          () => _security.createEmployee(session,
              displayName: name, password: password, role: role))) reload();
    } catch (error) {
      workflowError(context, error);
    }
  }

  Future<void> _setActive(BuildContext context, DatabaseRow user, bool active,
      VoidCallback reload) async {
    if (await workflowForm(
        context,
        active ? 'Réactiver ce compte' : 'Désactiver ce compte',
        [
          Text(user['display_name'] as String),
          if (!active)
            const Text('Les sessions de ce compte seront révoquées.'),
        ],
        () => _security.setActive(session, user['id'] as String, active),
        submitLabel: 'Confirmer')) reload();
  }

  Future<void> _settings(BuildContext context, VoidCallback reload) async {
    try {
      await session.check('settings.manage');
      final rows = await _security.db.query('qsm_settings',
          where:
              "key IN ('pos_discount_limit_minor','expense_approval_minor')");
      final currencyCode = await configuredCurrencyCode(_security.db);
      final settings = {
        for (final row in rows) row['key']: int.parse(row['value'] as String)
      };
      if (!context.mounted) return;
      var discount = settings['pos_discount_limit_minor'] ?? 0,
          expense = settings['expense_approval_minor'] ?? 0;
      if (await workflowForm(
          context,
          'Seuils d’approbation',
          [
            workflowMoney('Remise maximale sans autorisation ($currencyCode)',
                (value) => discount = value,
                initial: discount),
            workflowMoney('Dépense soumise à approbation à partir de ($currencyCode)',
                (value) => expense = value,
                initial: expense),
          ],
          () => _security.db.transaction((txn) async {
                await session.check('settings.manage', executor: txn);
                for (final (key, amount) in [
                  ('pos_discount_limit_minor', discount),
                  ('expense_approval_minor', expense)
                ]) {
                  await txn.insert(
                      'qsm_settings', {'key': key, 'value': amount.toString()},
                      conflictAlgorithm: ConflictAlgorithm.replace);
                }
                await session.audit(
                    txn, 'APPROVAL_THRESHOLDS_CHANGED', 'settings', null);
              }))) reload();
    } catch (error) {
      workflowError(context, error);
    }
  }

  Future<void> _manageOwnAccount(
      BuildContext context, VoidCallback reload) async {
    try {
      var currentPassword = '', newPassword = '';
      if (await workflowForm(
          context,
          'Gérer mon compte',
          [
            Text(session.displayName),
            Text('Identifiant: ${session.userId}'),
            const SizedBox(height: 16),
            QsmPasswordField(
                validator: requiredText,
                labelText: 'Mot de passe actuel',
                onSaved: (value) => currentPassword = value!),
            QsmPasswordField(
                validator: requiredText,
                labelText: 'Nouveau mot de passe',
                onSaved: (value) => newPassword = value!),
          ],
          () => _security.changePassword(session, currentPassword, newPassword),
          submitLabel: 'Changer le mot de passe')) reload();
    } catch (error) {
      workflowError(context, error);
    }
  }

  Future<void> _viewActiveSessions(
      BuildContext context, VoidCallback reload) async {
    try {
      final sessions = await _security.activeSessions(session);
      if (!context.mounted) return;
      await workflowDetails(context, 'Sessions actives (${sessions.length})', [
        for (final s in sessions)
          ListTile(
            leading: const Icon(Icons.smartphone),
            title: Text(s['display_name'] as String),
            subtitle: Text([
              s['username'],
              s['device_label'],
              s['platform'],
              _formatDate(s['created_at'] as String),
            ].whereType<String>().join(' · ')),
            trailing: s['token_hash'] == sha256Text(session.token)
                ? const Icon(Icons.circle, size: 8, color: Colors.green)
                : IconButton(
                    icon: const Icon(Icons.logout),
                    tooltip: 'Révoquer cette session',
                    onPressed: () => _revokeSession(context, s, reload),
                  ),
          ),
      ]);
    } catch (error) {
      workflowError(context, error);
    }
  }

  Future<void> _revokeSession(BuildContext context, DatabaseRow sessionData,
      VoidCallback reload) async {
    if (await workflowForm(
        context,
        'Révoquer cette session ?',
        [
          Text(sessionData['display_name'] as String),
          Text(sessionData['device_label'] as String),
          const Text('L’utilisateur devra se reconnecter.'),
        ],
        () => _security.revokeSession(session, sessionData['id'] as String),
        submitLabel: 'Révoquer')) reload();
  }

  String _formatDate(String isoDate) {
    try {
      final date = DateTime.parse(isoDate);
      return '${date.day}/${date.month}/${date.year} ${date.hour}:${date.minute.toString().padLeft(2, '0')}';
    } catch (_) {
      return isoDate;
    }
  }
}

class _RoleScreen extends StatefulWidget {
  const _RoleScreen({required this.session});
  final QsmSession session;

  @override
  State<_RoleScreen> createState() => _RoleScreenState();
}

class _RoleScreenState extends State<_RoleScreen> {
  String _role = 'VIEWER';
  bool _saving = false;

  @override
  Widget build(BuildContext context) =>
      WorkflowPage<(List<DatabaseRow>, List<DatabaseRow>, Set<String>)>(
        title: 'Permissions des rôles',
        load: () async {
          await widget.session.check('roles.manage');
          final db = widget.session.repository.db;
          final (roles, permissions, grants) = await (
            db.query('qsm_roles', where: "code != 'OWNER'", orderBy: 'label'),
            db.query('qsm_permissions', orderBy: 'label'),
            db.query('qsm_role_permissions',
                where: 'role_id = ?', whereArgs: [_role]),
          ).wait;
          return (
            roles,
            permissions,
            grants.map((grant) => grant['permission_code'] as String).toSet()
          );
        },
        content: (context, data, reload) {
          final (roles, permissions, enabled) = data;
          return workflowList([
            DropdownButton<String>(
                value: _role,
                items: [
                  for (final row in roles)
                    DropdownMenuItem(
                        value: row['id'] as String,
                        child: Text(row['label'] as String)),
                ],
                onChanged: _saving
                    ? null
                    : (value) {
                        setState(() => _role = value!);
                        reload();
                      }),
          ], [
            for (final item in permissions)
              SwitchListTile(
                title: Text(item['label'] as String),
                value: enabled.contains(item['code']),
                onChanged: _saving
                    ? null
                    : (value) async {
                        setState(() => _saving = true);
                        try {
                          await widget.session.repository.setRolePermission(
                              widget.session,
                              _role,
                              item['code'] as String,
                              value);
                          reload();
                        } catch (error) {
                          workflowError(context, error);
                        } finally {
                          if (mounted) setState(() => _saving = false);
                        }
                      },
              ),
          ]);
        },
      );
}
