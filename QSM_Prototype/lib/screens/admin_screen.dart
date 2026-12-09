import 'package:flutter/material.dart';
import 'package:sqflite/sqflite.dart';

import '../data/security_repository.dart';
import '../widgets/save_dialog.dart';
import '../widgets/workflow_widgets.dart';

class AdminScreen extends StatelessWidget {
  const AdminScreen({super.key, required this.session});
  final QsmSession session;

  SecurityRepository get _security => session.repository;

  @override
  Widget build(BuildContext context) =>
      WorkflowPage<(List<DatabaseRow>, List<DatabaseRow>)>(
        title: 'Administration locale',
        load: () => (
          session.can('users.manage')
              ? _security.users(session)
              : Future.value(<DatabaseRow>[]),
          session.can('audit.read')
              ? _security.auditLog(session)
              : Future.value(<DatabaseRow>[]),
        ).wait,
        content: (context, data, reload) {
          final (users, journal) = data;
          return workflowList([
            if (session.can('users.manage'))
              workflowAction('Nouveau compte', Icons.person_add_outlined,
                  () => _employee(context, reload)),
            if (session.can('roles.manage'))
              workflowAction(
                  'Permissions des rôles',
                  Icons.admin_panel_settings_outlined,
                  () => Navigator.of(context).push(MaterialPageRoute<void>(
                      builder: (_) => _RoleScreen(session: session)))),
            if (session.can('settings.manage'))
              workflowAction('Seuils d’approbation', Icons.settings_outlined,
                  () => _settings(context, reload)),
          ], [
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
            if (session.can('audit.read')) ...[
              const Divider(),
              Text('Journal d’audit',
                  style: Theme.of(context).textTheme.titleMedium),
              for (final event in journal)
                ListTile(
                    title: Text(event['action'] as String),
                    subtitle: Text([
                      event['actor_name'],
                      event['entity_type'],
                      event['created_at']
                    ].whereType<String>().join(' · '))),
            ],
          ]);
        },
      );

  Future<void> _employee(BuildContext context, VoidCallback reload) async {
    try {
      await session.check('users.manage');
      final roles = rowOptions(
          await _security.db
              .query('qsm_roles', where: "code != 'OWNER'", orderBy: 'label'),
          (row) => row['label'] as String);
      if (!context.mounted) return;
      var user = '', name = '', password = '', role = 'VIEWER';
      if (await workflowForm(
          context,
          'Nouveau compte',
          [
            workflowText('Identifiant', (value) => user = value,
                required: true),
            workflowText('Nom affiché', (value) => name = value,
                required: true),
            workflowSelect('Rôle', roles, (value) => role = value!,
                initial: role),
            TextFormField(
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                validator: requiredText,
                decoration:
                    const InputDecoration(labelText: 'Mot de passe du compte'),
                onSaved: (value) => password = value!),
          ],
          () => _security.createEmployee(session,
              username: user,
              displayName: name,
              password: password,
              role: role))) reload();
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
            workflowMoney('Remise maximale sans autorisation',
                (value) => discount = value,
                initial: discount),
            workflowMoney('Dépense soumise à approbation à partir de',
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
