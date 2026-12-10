import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../data/local_backup_repository.dart';
import '../widgets/save_dialog.dart';
import '../widgets/workflow_widgets.dart';

class LocalBackupScreen extends StatelessWidget {
  const LocalBackupScreen({
    super.key,
    required this.repository,
    required this.restore,
  });

  final LocalBackupRepository repository;
  final Future<void> Function(PreparedLocalBackup) restore;

  @override
  Widget build(BuildContext context) => WorkflowPage<bool>(
        title: 'Sauvegardes locales',
        load: () async {
          await repository.session.check('backup.manage');
          return repository.previousBackup.exists();
        },
        content: (context, hasArchive, reload) => workflowList([
          workflowAction('Créer une sauvegarde', Icons.save_outlined,
              () => _export(context)),
          workflowAction('Restaurer une sauvegarde', Icons.restore,
              () => _restore(context)),
          if (hasArchive)
            workflowAction('Exporter l’état précédent', Icons.download_outlined,
                () => _exportPrevious(context)),
        ], const [
          Text(
            'Choisissez un dossier pour le fichier chiffré et conservez sa phrase secrète. '
            'Elle sera demandée pour récupérer les données.',
          ),
        ]),
      );

  Future<void> _export(BuildContext context) async {
    try {
      var password = '', confirmation = '';
      Uint8List? data;
      final agreed = await workflowForm(context, 'Créer une sauvegarde', [
        _password('Phrase secrète (12 caractères minimum)',
            onSave: (value) => password = value),
        _password('Confirmer la phrase secrète',
            onSave: (value) => confirmation = value),
      ], () async {
        if (password != confirmation) {
          throw ArgumentError('Les phrases secrètes doivent correspondre.');
        }
        data = await repository.create(password);
      }, submitLabel: 'Choisir le fichier');
      if (!agreed || !context.mounted) return;
      final day = DateTime.now().toIso8601String().substring(0, 10);
      await _save(context, 'QSM-$day.qsmbackup', data!);
    } catch (error) {
      workflowError(context, error);
    }
  }

  Future<void> _exportPrevious(BuildContext context) async {
    try {
      await repository.session.check('backup.manage');
      final bytes = await repository.previousBackup.readAsBytes();
      if (context.mounted) {
        await _save(context, 'QSM-avant-restauration.qsmbackup', bytes);
      }
    } catch (error) {
      workflowError(context, error);
    }
  }

  Future<void> _save(BuildContext context, String name, Uint8List bytes) async {
    final saved = await FilePicker.saveFile(fileName: name, bytes: bytes);
    if (saved == null) return;
    await repository.recordExport();
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Sauvegarde chiffrée enregistrée.')),
      );
    }
  }

  Future<void> _restore(BuildContext context) async {
    PreparedLocalBackup? prepared;
    try {
      await repository.session.check('backup.manage');
      final selected = await FilePicker.pickFile(
        dialogTitle: 'Choisir une sauvegarde QSM',
      );
      if (selected == null || !context.mounted) return;
      if (!selected.name.toLowerCase().endsWith('.qsmbackup')) {
        throw ArgumentError('Choisir un fichier .qsmbackup.');
      }
      final file = selected.xFile;
      if (await file.length() > LocalBackupRepository.maximumFileSize) {
        throw ArgumentError('La sauvegarde dépasse la limite de 64 Mio.');
      }
      if (!context.mounted) return;
      var password = '';
      final confirmed = await workflowForm(context, 'Restaurer la sauvegarde', [
        Text(selected.name),
        const Text(
          'Les données et les comptes de ce poste seront remplacés par ceux du fichier. '
          'QSM gardera une copie chiffrée de la base actuelle avec la phrase secrète saisie ici.',
        ),
        _password('Phrase secrète de la sauvegarde',
            onSave: (value) => password = value),
      ], () async {
        prepared =
            await repository.prepareRestore(await file.readAsBytes(), password);
      }, submitLabel: 'Vérifier et restaurer');
      if (!confirmed || !context.mounted) return;
      final backup = prepared!;
      prepared = null;
      await restore(backup);
    } catch (error) {
      workflowError(context, error);
    } finally {
      await prepared?.discard();
    }
  }

  Widget _password(String label, {required ValueChanged<String> onSave}) =>
      TextFormField(
        obscureText: true,
        enableSuggestions: false,
        autocorrect: false,
        decoration: InputDecoration(labelText: label),
        validator: requiredText,
        onSaved: (value) => onSave(value ?? ''),
      );
}
