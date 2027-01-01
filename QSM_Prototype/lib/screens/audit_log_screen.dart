import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:csv/csv.dart';

import '../data/security_repository.dart';
import '../widgets/workflow_widgets.dart';

class AuditLogScreen extends StatefulWidget {
  const AuditLogScreen({super.key, required this.session});

  final QsmSession session;

  @override
  State<AuditLogScreen> createState() => _AuditLogScreenState();
}

class _AuditLogScreenState extends State<AuditLogScreen> {
  String? _selectedUserId;
  String? _selectedAction;
  String? _selectedEntity;
  DateTime? _fromDate;
  DateTime? _toDate;
  int _limit = 200;

  @override
  Widget build(BuildContext context) {
    return WorkflowPage<(List<DatabaseRow>, List<DatabaseRow>, List<DatabaseRow>, List<DatabaseRow>)>(
      title: 'Journal d’audit détaillé',
      load: () => (
        widget.session.repository.auditLog(
          widget.session,
          userId: _selectedUserId,
          action: _selectedAction,
          entityType: _selectedEntity,
          fromDate: _fromDate,
          toDate: _toDate,
          limit: _limit,
        ),
        widget.session.repository.auditUsers(widget.session),
        widget.session.repository.auditActions(widget.session),
        widget.session.repository.auditEntities(widget.session),
      ).wait,
      content: (context, data, reload) {
        final (events, users, actions, entities) = data;
        return workflowList([
          workflowAction('Filtres', Icons.filter_list_outlined, () => _showFilters(context, users, actions, entities, reload)),
          workflowAction('Exporter en CSV', Icons.download_outlined, () => _exportToCsv(context, events)),
          workflowAction('Exporter en JSON', Icons.code_outlined, () => _exportToJson(context, events)),
          workflowAction('Réinitialiser les filtres', Icons.refresh_outlined, () => _resetFilters(reload)),
        ], [
          if (_selectedUserId != null || _selectedAction != null || _selectedEntity != null || _fromDate != null || _toDate != null)
            Chip(
              label: const Text('Filtres actifs'),
              deleteIcon: const Icon(Icons.close),
              onDeleted: () => _resetFilters(reload),
            ),
          Text('${events.length} événement(s)',
              style: Theme.of(context).textTheme.titleMedium),
          for (final event in events)
            ListTile(
              leading: Icon(_getActionIcon(event['action'] as String)),
              title: Text(event['action'] as String),
              subtitle: Text([
                event['actor_name'] ?? 'Inconnu',
                event['entity_type'],
                event['entity_id'],
                event['device_label'],
                _formatDate(event['created_at'] as String),
              ].whereType<String>().join(' · ')),
              trailing: IconButton(
                icon: const Icon(Icons.info_outline),
                onPressed: () => _showEventDetails(context, event),
              ),
            ),
        ]);
      },
    );
  }

  Future<void> _showFilters(
    BuildContext context,
    List<DatabaseRow> users,
    List<DatabaseRow> actions,
    List<DatabaseRow> entities,
    VoidCallback reload,
  ) async {
    var userId = _selectedUserId;
    var action = _selectedAction;
    var entity = _selectedEntity;
    var fromDateStr = _fromDate?.toIso8601String().split('T').first ?? '';
    var toDateStr = _toDate?.toIso8601String().split('T').first ?? '';
    var limit = _limit;

    final submitted = await workflowForm(
      context,
      'Filtrer le journal d’audit',
      [
        if (users.isNotEmpty)
          workflowSelect(
            'Utilisateur',
            {for (final u in users) u['display_name'] as String: u['id'] as String},
            (value) => userId = value,
            initial: _selectedUserId != null ? users.firstWhere((u) => u['id'] == _selectedUserId)['display_name'] as String? : null,
          ),
        if (actions.isNotEmpty)
          workflowSelect(
            'Action',
            {for (final a in actions) a['action'] as String: a['action'] as String},
            (value) => action = value,
            initial: _selectedAction,
          ),
        if (entities.isNotEmpty)
          workflowSelect(
            'Type d’entité',
            {for (final e in entities) e['entity_type'] as String: e['entity_type'] as String},
            (value) => entity = value,
            initial: _selectedEntity,
          ),
        workflowText('Date de début (YYYY-MM-DD)', (value) => fromDateStr = value,
            initial: fromDateStr),
        workflowText('Date de fin (YYYY-MM-DD)', (value) => toDateStr = value,
            initial: toDateStr),
        workflowText('Limite de résultats', (value) => limit = int.tryParse(value) ?? 0,
            initial: _limit.toString()),
      ],
      () async {
        if (limit < 1 || limit > 5000) {
          throw ArgumentError('La limite doit être comprise entre 1 et 5 000.');
        }
        DateTime? parseDate(String value, String label) {
          if (value.isEmpty) return null;
          final date = DateTime.tryParse(value);
          if (date == null ||
              !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value) ||
              DateUtils.dateOnly(date).toIso8601String().substring(0, 10) !=
                  value) {
            throw ArgumentError('Saisir une date $label au format AAAA-MM-JJ.');
          }
          return DateUtils.dateOnly(date);
        }

        final fromDate = parseDate(fromDateStr, 'de début');
        final toDate = parseDate(toDateStr, 'de fin');
        if (fromDate != null && toDate != null && fromDate.isAfter(toDate)) {
          throw ArgumentError('La date de début doit précéder la date de fin.');
        }
        setState(() {
          _selectedUserId = userId;
          _selectedAction = action;
          _selectedEntity = entity;
          _fromDate = fromDate;
          _toDate = toDate;
          _limit = limit;
        });
        reload();
      },
      submitLabel: 'Appliquer',
    );
    if (submitted && mounted) reload();
  }

  void _resetFilters(VoidCallback reload) {
    setState(() {
      _selectedUserId = null;
      _selectedAction = null;
      _selectedEntity = null;
      _fromDate = null;
      _toDate = null;
      _limit = 200;
    });
    reload();
  }

  void _showEventDetails(BuildContext context, DatabaseRow event) {
    final detailsJson = event['details_json'] as String?;
    Map<String, dynamic>? details;
    if (detailsJson != null && detailsJson.isNotEmpty) {
      try {
        details = jsonDecode(detailsJson) as Map<String, dynamic>;
      } catch (_) {}
    }

    workflowDetails(context, 'Détails de l’événement', [
      _detailRow('ID', event['id'] as String?),
      _detailRow('Action', event['action'] as String?),
      _detailRow('Type d’entité', event['entity_type'] as String?),
      _detailRow('ID d’entité', event['entity_id'] as String?),
      _detailRow('Acteur', event['actor_name'] as String?),
      _detailRow('ID Acteur', event['actor_user_id'] as String?),
      _detailRow('Appareil', event['device_label'] as String?),
      _detailRow('ID Appareil', event['device_id'] as String?),
      _detailRow('Adresse IP', event['ip_address'] as String?),
      _detailRow('Date', _formatDate(event['created_at'] as String?)),
      const Divider(),
      if (details != null && details.isNotEmpty) ...[
        Text('Détails additionnels',
            style: Theme.of(context).textTheme.titleMedium),
        for (final entry in details.entries)
          _detailRow(entry.key, entry.value.toString()),
      ] else
        const Text('Aucun détail additionnel'),
    ]);
  }

  Widget _detailRow(String label, String? value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 120,
            child: Text(
              '$label:',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
          Expanded(
            child: Text(value ?? 'N/A'),
          ),
        ],
      ),
    );
  }

  Future<void> _exportToCsv(BuildContext context, List<DatabaseRow> events) async {
    try {
      final rows = [
        ['ID', 'Action', 'Entité', 'ID Entité', 'Acteur', 'Appareil', 'Date', 'Détails'],
        for (final event in events)
          [
            event['id'],
            event['action'],
            event['entity_type'],
            event['entity_id'],
            event['actor_name'],
            event['device_label'],
            event['created_at'],
            event['details_json'],
          ],
      ];
      final csv = const ListToCsvConverter().convert(rows);
      await _saveFile(context, 'audit_log.csv', csv);
    } catch (error) {
      workflowError(context, error);
    }
  }

  Future<void> _exportToJson(BuildContext context, List<DatabaseRow> events) async {
    try {
      final json = jsonEncode(events);
      await _saveFile(context, 'audit_log.json', json);
    } catch (error) {
      workflowError(context, error);
    }
  }

  Future<void> _saveFile(BuildContext context, String filename, String content) async {
    final saved = await FilePicker.saveFile(
      fileName: filename,
      mimeType: filename.endsWith('.csv') ? 'text/csv' : 'application/json',
      bytes: Uint8List.fromList(utf8.encode(content)),
    );
    if (saved != null && context.mounted) {
      workflowDetails(context, 'Export réussi', [
        Text('Fichier sauvegardé : $saved'),
      ]);
    }
  }

  String _formatDate(String? isoDate) {
    if (isoDate == null) return 'N/A';
    try {
      final date = DateTime.parse(isoDate);
      return '${date.day}/${date.month}/${date.year} ${date.hour}:${date.minute.toString().padLeft(2, '0')}:${date.second.toString().padLeft(2, '0')}';
    } catch (_) {
      return isoDate;
    }
  }

  IconData _getActionIcon(String action) {
    final lower = action.toLowerCase();
    if (lower.contains('login') || lower.contains('logout')) return Icons.login;
    if (lower.contains('create') || lower.contains('add')) return Icons.add_circle_outline;
    if (lower.contains('delete') || lower.contains('remove')) return Icons.delete_outline;
    if (lower.contains('update') || lower.contains('change') || lower.contains('edit')) return Icons.edit;
    if (lower.contains('revoke') || lower.contains('disable')) return Icons.block;
    if (lower.contains('enable') || lower.contains('activate')) return Icons.check_circle;
    if (lower.contains('sync')) return Icons.sync;
    if (lower.contains('import') || lower.contains('export')) return Icons.import_export;
    return Icons.info_outline;
  }
}
