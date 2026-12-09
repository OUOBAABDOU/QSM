import 'package:flutter/material.dart';
import '../data/operation_transaction.dart';
import 'session_scope.dart';

class SaveDialog extends StatefulWidget {
  const SaveDialog({
    super.key,
    required this.title,
    required this.content,
    required this.onSave,
    this.submitLabel = 'Enregistrer',
    this.permission,
  });

  final String title;
  final Widget content;
  final Future<void> Function() onSave;
  final String submitLabel;
  final String? permission;

  @override
  State<SaveDialog> createState() => _SaveDialogState();
}

class _SaveDialogState extends State<SaveDialog> {
  final _formKey = GlobalKey<FormState>();
  bool _saving = false;
  String? _error;

  Future<void> _submit() async {
    final form = _formKey.currentState!;
    if (_saving || !form.validate()) return;
    form.save();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final session = SessionScope.of(context);
      final permission = widget.permission;
      if (permission != null) await session?.check(permission);
      if (session != null && permission != null) {
        await inTransaction(
            session.repository.db,
            (txn) => session.audit(txn, 'WORKFLOW_AUTHORIZED', permission, null,
                details: {'form': widget.title}));
      }
      await widget.onSave();
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = switch (error) {
          ArgumentError(:final message) => message.toString(),
          StateError(:final message) => message,
          _ => error.toString(),
        };
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        title: Text(widget.title),
        content: SizedBox(
          width: 580,
          child: SingleChildScrollView(
            child: Form(
              key: _formKey,
              child: IgnorePointer(ignoring: _saving, child: widget.content),
            ),
          ),
        ),
        actions: [
          if (_error != null)
            Text(_error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
          TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(false),
            child: const Text('Annuler'),
          ),
          FilledButton(
              onPressed: _saving ? null : _submit,
              child: Text(widget.submitLabel)),
        ],
      ),
    );
  }
}

String? requiredText(String? value) =>
    value == null || value.trim().isEmpty ? 'Champ obligatoire' : null;

double? parseDecimal(String? value) {
  final parsed = double.tryParse((value ?? '').trim().replaceAll(',', '.'));
  return parsed != null && parsed.isFinite ? parsed : null;
}

String? positiveQuantity(String? value) {
  final quantity = parseDecimal(value);
  return quantity == null || quantity <= 0
      ? 'Saisir une quantité positive'
      : null;
}

String quantityText(num quantity) {
  final text = double.parse(quantity.toStringAsPrecision(12)).toString();
  return text.endsWith('.0') ? text.substring(0, text.length - 2) : text;
}
