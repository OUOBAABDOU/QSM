import 'package:flutter/material.dart';

import '../data/money.dart';
import 'save_dialog.dart';

typedef DatabaseRow = Map<String, Object?>;

class WorkflowPage<T> extends StatefulWidget {
  const WorkflowPage(
      {super.key,
      this.title,
      this.writePermission,
      this.refresh,
      required this.load,
      required this.content});

  final String? title;
  final String? writePermission;
  final Listenable? refresh;
  final Future<T> Function() load;
  final Widget Function(BuildContext context, T data, VoidCallback reload)
      content;

  @override
  State<WorkflowPage<T>> createState() => _WorkflowPageState<T>();
}

class _WorkflowPageState<T> extends State<WorkflowPage<T>> {
  late Future<T> _data = widget.load();

  @override
  void initState() {
    super.initState();
    widget.refresh?.addListener(_reload);
  }

  @override
  void didUpdateWidget(covariant WorkflowPage<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refresh != widget.refresh) {
      oldWidget.refresh?.removeListener(_reload);
      widget.refresh?.addListener(_reload);
    }
  }

  @override
  void dispose() {
    widget.refresh?.removeListener(_reload);
    super.dispose();
  }

  void _reload() {
    if (mounted) {
      setState(() {
        _data = widget.load();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final body = FutureBuilder<T>(
      future: _data,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text('Chargement impossible. ${snapshot.error}'),
              TextButton(onPressed: _reload, child: const Text('Réessayer')),
            ]),
          );
        }
        if (!snapshot.hasData)
          return const Center(child: CircularProgressIndicator());
        return _WorkflowPermission(
            permission: widget.writePermission,
            child: Builder(
                builder: (context) =>
                    widget.content(context, snapshot.requireData, _reload)));
      },
    );
    final title = widget.title;
    return title == null
        ? body
        : Scaffold(appBar: AppBar(title: Text(title)), body: body);
  }
}

class _WorkflowPermission extends InheritedWidget {
  const _WorkflowPermission({required this.permission, required super.child});
  final String? permission;

  static String? of(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_WorkflowPermission>()
      ?.permission;

  @override
  bool updateShouldNotify(_WorkflowPermission oldWidget) =>
      permission != oldWidget.permission;
}

Widget workflowList(List<Widget> actions, List<Widget> children) => ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Wrap(spacing: 10, runSpacing: 8, children: actions),
        const SizedBox(height: 12),
        ...children,
      ],
    );

Widget workflowAction(String label, IconData icon, VoidCallback? onPressed) =>
    FilledButton.tonalIcon(
        onPressed: onPressed, icon: Icon(icon), label: Text(label));

Future<bool> workflowForm(
  BuildContext context,
  String title,
  List<Widget> fields,
  Future<void> Function() save, {
  String submitLabel = 'Enregistrer',
  String? permission,
}) async =>
    await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => SaveDialog(
        title: title,
        content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: fields),
        onSave: save,
        submitLabel: submitLabel,
        permission: permission ?? _WorkflowPermission.of(context),
      ),
    ) ??
    false;

Future<void> workflowDetails(
        BuildContext context, String title, List<Widget> details) =>
    showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(title),
        content: SizedBox(
            width: 580,
            child: SingleChildScrollView(
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 8,
                  children: details),
            )),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('Fermer')),
        ],
      ),
    );

void workflowError(BuildContext context, Object error) {
  if (!context.mounted) return;
  final message = error is StateError ? error.message : error.toString();
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}

Map<String, String> rowOptions(
        Iterable<DatabaseRow> rows, String Function(DatabaseRow) label,
        {String idColumn = 'id'}) =>
    {for (final row in rows) row[idColumn] as String: label(row)};

Widget workflowSelect(
  String label,
  Map<String, String> options,
  ValueChanged<String?> save, {
  String? initial,
  String? emptyLabel,
  ValueChanged<String?>? changed,
}) =>
    DropdownButtonFormField<String>(
      initialValue: initial ?? (emptyLabel != null ? '' : null),
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: [
        if (emptyLabel != null)
          DropdownMenuItem(value: '', child: Text(emptyLabel)),
        for (final option in options.entries)
          DropdownMenuItem(
              value: option.key,
              child: Text(option.value, overflow: TextOverflow.ellipsis)),
      ],
      validator: emptyLabel == null ? requiredText : null,
      onChanged: (value) => changed?.call(value == '' ? null : value),
      onSaved: (value) => save(value == '' ? null : value),
    );

Widget workflowText(
  String label,
  ValueChanged<String> save, {
  bool required = false,
  String? initial,
}) =>
    TextFormField(
      initialValue: initial,
      decoration: InputDecoration(labelText: label),
      validator: required ? requiredText : null,
      onSaved: (value) => save((value ?? '').trim()),
    );

Widget workflowNumber(
  String label,
  ValueChanged<double> save, {
  String? initial,
  bool positive = false,
  bool allowEmpty = false,
  double? maximum,
  String? helper,
}) =>
    TextFormField(
      initialValue: initial,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(labelText: label, helperText: helper),
      validator: (value) {
        if (allowEmpty && (value == null || value.trim().isEmpty)) return null;
        final number = parseDecimal(value);
        if (number == null || number < 0 || (positive && number == 0))
          return 'Saisir un nombre valide';
        if (maximum != null && number > maximum)
          return 'Maximum ${quantityText(maximum)}';
        return null;
      },
      onSaved: (value) => save(parseDecimal(value) ?? 0),
    );

Widget workflowMoney(
  String label,
  ValueChanged<int> save, {
  int? initial,
  bool positive = false,
  String? suffix,
}) {
  return TextFormField(
    initialValue: initial == null ? null : formatAmount(initial),
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    decoration: InputDecoration(labelText: label, suffixText: suffix),
    validator: (value) {
      final minor = parseMinorAmount(value);
      return minor == null || (positive && minor == 0)
          ? 'Saisir un montant valide avec au plus deux décimales'
          : null;
    },
    onSaved: (value) => save(parseMinorAmount(value)!),
  );
}

String? nonEmpty(String value) => value.isEmpty ? null : value;
