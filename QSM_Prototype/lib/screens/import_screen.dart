import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../data/security_repository.dart';
import '../imports/import_file.dart';
import '../imports/import_model.dart';
import '../imports/import_repository.dart';

// Isolate.run requires a closure whose context only holds sendable values.
// Keeping it at top level avoids capturing the widget State.
Future<ImportWorkbook> _parseImportWorkbook(
        String name, Uint8List bytes) =>
    Isolate.run(() => readImportWorkbook(name, bytes));

class ImportScreen extends StatefulWidget {
  const ImportScreen({super.key, required this.session});

  final QsmSession session;

  @override
  State<ImportScreen> createState() => _ImportScreenState();
}

class _ImportScreenState extends State<ImportScreen> {
  late final _repository = ImportRepository(widget.session);
  late final _kinds = ImportKind.values.where(_repository.canImport).toList();
  late ImportKind _kind = _kinds.first;
  ImportWorkbook? _workbook;
  int _sheetIndex = 0;
  Map<ImportField, int> _columns = {};
  ImportReview? _review;
  String? _error;
  int? _written;
  bool _busy = false;

  ImportSheet? get _sheet => _workbook?.sheets[_sheetIndex];

  ImportSelection get _selection => ImportSelection(
        kind: _kind,
        fileName: _workbook!.fileName,
        sheet: _sheet!,
        columns: _columns,
      );

  void _resetReview() {
    _review = null;
    _written = null;
    _error = null;
  }

  void _suggestColumns() {
    final sheet = _sheet;
    _columns = sheet == null ? {} : suggestImportColumns(_kind, sheet);
    _resetReview();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (error, stackTrace) {
      debugPrint('Import error (${_kind.name}): $error\n$stackTrace');
      if (mounted) {
        setState(() => _error = switch (error) {
              FormatException(:final message) => message,
              StateError(:final message) => message,
              _ => 'L’opération a échoué. Vérifie le fichier et réessaie.',
            });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _chooseFile() => _run(() async {
        await _repository.checkAccess(_kind);
        final file = await FilePicker.pickFile(
          dialogTitle: 'Choisir un fichier Excel ou CSV',
          type: FileType.custom,
          allowedExtensions: ['xlsx', 'csv'],
        );
        if (!mounted || file == null) return;
        setState(() {
          _workbook = null;
          _sheetIndex = 0;
          _suggestColumns();
        });

        final name = file.name;
        try {
          final bytes = await file.xFile.readAsBytes();
          final workbook = await _parseImportWorkbook(name, bytes);
          if (!mounted) return;
          setState(() {
            _workbook = workbook;
            _suggestColumns();
          });
        } on FormatException {
          await _repository.recordUnreadableFile(_kind, name);
          rethrow;
        } on FileSystemException {
          await _repository.recordUnreadableFile(_kind, name);
          throw const FormatException('QSM ne peut pas lire ce fichier.');
        }
      });

  Future<void> _validate() => _run(() async {
        final review = await _repository.preview(_selection);
        if (mounted) setState(() => _review = review);
      });

  Future<void> _confirm() async {
    final selection = _selection;
    final count = _review!.count;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Enregistrer $count ligne(s) ?'),
        content: Text('${selection.kind.label} · ${selection.fileName}'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Confirmer l’import'),
          ),
        ],
      ),
    );
    if (!mounted || accepted != true) return;
    await _run(() async {
      final review = await _repository.apply(selection);
      if (!mounted) return;
      setState(() {
        _review = review;
        _written = review.canApply ? review.count : null;
      });
    });
  }

  Future<void> _saveReport() => _run(() async {
        await _repository.checkAccess(_kind);
        final report = [
          'Rapport d’import QSM',
          _workbook!.fileName,
          '${_kind.label} · ${_sheet!.name}',
          '',
          ..._review!.issues.map((issue) => issue.toString()),
        ].join('\r\n');
        final saved = await FilePicker.saveFile(
          fileName: 'QSM-rapport-import.txt',
          mimeType: 'text/plain',
          bytes: Uint8List.fromList(utf8.encode(report)),
        );
        if (saved != null && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Rapport d’erreurs enregistré.')),
          );
        }
      });

  @override
  Widget build(BuildContext context) {
    final sheet = _sheet;
    final review = _review;
    final written = _written;
    return Scaffold(
      appBar: AppBar(title: const Text('Importer des données')),
      body: SafeArea(
        top: false,
        child: _kinds.isEmpty
            ? const Center(child: Text('Accès à l’import refusé.'))
            : Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 900),
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      DropdownButtonFormField<ImportKind>(
                        initialValue: _kind,
                        decoration:
                            const InputDecoration(labelText: 'Type de données'),
                        items: [
                          for (final kind in _kinds)
                            DropdownMenuItem(
                                value: kind, child: Text(kind.label)),
                        ],
                        onChanged: _busy
                            ? null
                            : (kind) {
                                if (kind == null) return;
                                setState(() {
                                  _kind = kind;
                                  _suggestColumns();
                                });
                              },
                      ),
                      const SizedBox(height: 12),
                      const Text(
                          'Place les noms des colonnes sur la première ligne du fichier.'),
                      if (_kind == ImportKind.openingStock)
                        const Padding(
                          padding: EdgeInsets.only(top: 8),
                          child: Text(
                              'Utilise des références de produits déjà créés et le nom ou le code de chaque emplacement, par exemple MAG-01 ou DEP-01.'),
                        ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: OutlinedButton.icon(
                          onPressed: _busy ? null : _chooseFile,
                          icon: const Icon(Icons.file_open_outlined),
                          label: const Text('Choisir un fichier Excel ou CSV'),
                        ),
                      ),
                      if (_busy) const LinearProgressIndicator(),
                      if (_error case final String error)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Text(error,
                              style: TextStyle(
                                  color: Theme.of(context).colorScheme.error)),
                        ),
                      if (written != null)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Text('$written ligne(s) enregistrée(s).',
                              style: Theme.of(context).textTheme.titleMedium),
                        ),
                      if (sheet != null) ...[
                        const SizedBox(height: 8),
                        Text(_workbook!.fileName,
                            style: Theme.of(context).textTheme.titleMedium),
                        if (_workbook!.sheets.length > 1)
                          Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: DropdownButtonFormField<int>(
                              key: ObjectKey(_workbook),
                              initialValue: _sheetIndex,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                  labelText: 'Feuille Excel'),
                              items: [
                                for (final (index, sheet)
                                    in _workbook!.sheets.indexed)
                                  DropdownMenuItem(
                                      value: index, child: Text(sheet.name)),
                              ],
                              onChanged: _busy
                                  ? null
                                  : (index) {
                                      if (index == null) return;
                                      setState(() {
                                        _sheetIndex = index;
                                        _suggestColumns();
                                      });
                                    },
                            ),
                          ),
                        const SizedBox(height: 16),
                        Text('Correspondance des colonnes',
                            style: Theme.of(context).textTheme.titleMedium),
                        for (final field in _kind.fields)
                          _columnPicker(sheet, field),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: FilledButton.icon(
                            onPressed:
                                _busy || written != null ? null : _validate,
                            icon: const Icon(Icons.fact_check_outlined),
                            label: const Text('Vérifier le fichier'),
                          ),
                        ),
                        if (review != null) ..._reviewWidgets(sheet, review),
                      ],
                    ],
                  ),
                ),
              ),
      ),
    );
  }

  Widget _columnPicker(ImportSheet sheet, ImportField field) => Padding(
        padding: const EdgeInsets.only(top: 10),
        child: DropdownButtonFormField<int>(
          key: ValueKey((_kind, sheet, field)),
          initialValue: _columns[field] ?? -1,
          isExpanded: true,
          decoration: InputDecoration(
            labelText:
                '${field.label}${_kind.requiredFields.contains(field) ? ' *' : ''}',
          ),
          items: [
            const DropdownMenuItem(value: -1, child: Text('Aucune colonne')),
            for (final (index, header) in sheet.header.values.indexed)
              DropdownMenuItem(
                value: index,
                child: Text(
                    '${index + 1} · ${header.trim().isEmpty ? 'Colonne sans titre' : header}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: _busy
              ? null
              : (column) {
                  if (column == null) return;
                  setState(() {
                    if (column == -1) {
                      _columns.remove(field);
                    } else {
                      _columns[field] = column;
                    }
                    _resetReview();
                  });
                },
        ),
      );

  List<Widget> _reviewWidgets(ImportSheet sheet, ImportReview review) {
    final sample = sheet.rows.take(10).toList();
    final fields = _kind.fields.where(_columns.containsKey).toList();
    return [
      const SizedBox(height: 16),
      Text(
          '${sheet.rows.length} ligne(s) lue(s) · ${review.count} prête(s) · ${review.issues.length} erreur(s)'),
      if (review.ignored > 0)
        Text('${review.ignored} ligne(s) de stock à quantité nulle.'),
      if (review.issues.isNotEmpty) ...[
        for (final issue in review.issues.take(12))
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(issue.toString(),
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ),
        if (review.issues.length > 12)
          const Text('Le rapport contient toutes les erreurs.'),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _busy ? null : _saveReport,
            icon: const Icon(Icons.download_outlined),
            label: const Text('Enregistrer le rapport d’erreurs'),
          ),
        ),
      ],
      if (sample.isNotEmpty && fields.isNotEmpty) ...[
        const SizedBox(height: 12),
        Text('Aperçu · ${sample.length} première(s) ligne(s)'),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            columns: [
              const DataColumn(label: Text('Ligne')),
              for (final field in fields) DataColumn(label: Text(field.label)),
            ],
            rows: [
              for (final row in sample)
                DataRow(cells: [
                  DataCell(Text(row.number.toString())),
                  for (final field in fields)
                    DataCell(
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 200),
                        child: Text(row.cell(_columns[field]),
                            maxLines: 2, overflow: TextOverflow.ellipsis),
                      ),
                    ),
                ]),
            ],
          ),
        ),
      ],
      if (review.canApply && _written == null)
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.icon(
            onPressed: _busy ? null : _confirm,
            icon: const Icon(Icons.save_outlined),
            label: const Text('Enregistrer l’import'),
          ),
        ),
    ];
  }
}
