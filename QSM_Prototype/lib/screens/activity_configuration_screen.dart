import 'package:flutter/material.dart';

import '../data/activity_configuration_repository.dart';
import '../data/experience_repository.dart';
import '../data/security_repository.dart';

class ActivityConfigurationScreen extends StatefulWidget {
  const ActivityConfigurationScreen(
      {super.key, required this.session, this.setup = false});
  final QsmSession session;
  final bool setup;

  @override
  State<ActivityConfigurationScreen> createState() =>
      _ActivityConfigurationScreenState();
}

class _ActivityConfigurationScreenState
    extends State<ActivityConfigurationScreen> {
  late final repo = ActivityConfigurationRepository(widget.session);
  ActivityConfiguration? draft;
  Object? error;
  bool saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final value = await repo.load();
      if (!mounted) return;
      setState(() {
        draft = value;
        if (widget.setup) _suggest(value.activity);
        error = null;
      });
    } catch (e) {
      if (mounted) setState(() => error = e);
    }
  }

  void _suggest(ActivityProfile activity) {
    final d = draft!;
    const seededUnits = {
      'pièce',
      'unité',
      'kg',
      'g',
      'tonne',
      'litre',
      'ml',
      'm',
      'm²',
      'm³',
      'cm',
      'carton',
      'rouleau',
      'boîte',
      'paquet',
      'sac',
      'bouteille',
      'canette',
      'casier',
      'verre',
      'portion',
      'assiette',
      'brochette',
      'plat',
    };
    const suggestedFields = {
      'Marque',
      'Matière',
      'Taille',
      'Couleur',
      'Contenance',
    };
    bool contains(Iterable<String> names, String name) =>
        names.any((n) => normalizedConfigName(n) == normalizedConfigName(name));
    final categories = [
      for (final c in d.categories)
        ConfigCategory(c.id, c.name,
            active: c.id.startsWith('seed_')
                ? suggestedCategories(activity).any((name) =>
                    normalizedConfigName(name) == normalizedConfigName(c.name))
                : c.active),
    ];
    final units = [
      for (final u in d.units)
        ConfigUnit(u.original, u.name,
            active: seededUnits.contains(u.original.trim().toLowerCase())
                ? suggestedUnits(activity).any((name) =>
                    normalizedConfigName(name) == normalizedConfigName(u.name))
                : u.active),
    ];
    final fields = [
      for (final f in d.fields)
        ProductField(f.id, f.name, f.kind,
            active: suggestedFields.contains(f.name)
                ? switch (activity) {
                    ActivityProfile.hardware =>
                      f.name == 'Marque' || f.name == 'Matière',
                    ActivityProfile.clothing =>
                      f.name == 'Taille' || f.name == 'Couleur',
                    ActivityProfile.food => f.name == 'Marque',
                    ActivityProfile.maquis =>
                      f.name == 'Marque' || f.name == 'Contenance',
                    _ => false,
                  }
                : f.active),
    ];
    for (final name in suggestedCategories(activity)) {
      if (!contains(categories.map((c) => c.name), name)) {
        categories.add(ConfigCategory(newConfigurationId(), name));
      }
    }
    for (final name in suggestedUnits(activity)) {
      if (!contains(units.map((u) => u.name), name)) {
        units.add(ConfigUnit('new:${newConfigurationId()}', name));
      }
    }
    final names = switch (activity) {
      ActivityProfile.hardware => ['Marque', 'Matière'],
      ActivityProfile.clothing => ['Taille', 'Couleur'],
      ActivityProfile.food => ['Marque'],
      ActivityProfile.maquis => ['Marque', 'Contenance'],
      _ => <String>[],
    };
    for (final name in names) {
      if (!contains(fields.map((f) => f.name), name)) {
        fields.add(ProductField(newConfigurationId(), name, 'text'));
      }
    }
    draft = ActivityConfiguration(
        version: d.version,
        activity: activity,
        categories: categories,
        units: units,
        fields: fields,
        advancedAccess: d.advancedAccess,
        enabledModules: d.enabledModules);
  }

  void _replace(
      {List<ConfigCategory>? categories,
      List<ConfigUnit>? units,
      List<ProductField>? fields,
      bool? advancedAccess,
      Set<String>? enabledModules}) {
    final d = draft!;
    setState(() => draft = ActivityConfiguration(
        version: d.version,
        activity: d.activity,
        categories: categories ?? d.categories,
        units: units ?? d.units,
        fields: fields ?? d.fields,
        advancedAccess: advancedAccess ?? d.advancedAccess,
        enabledModules: enabledModules ?? d.enabledModules));
  }

  Future<({String name, String kind, bool active})?> _edit(String title,
      {String name = '',
      String kind = 'text',
      bool active = true,
      bool field = false,
      bool lockKind = false,
      bool allowArchive = false}) async {
    return showDialog<({String name, String kind, bool active})>(
        context: context,
        builder: (_) => _ConfigurationItemDialog(
            title: title,
            name: name,
            kind: kind,
            active: active,
            field: field,
            lockKind: lockKind,
            allowArchive: allowArchive));
  }

  Future<void> _category([int? index]) async {
    final old = index == null ? null : draft!.categories[index];
    final result = await _edit('Catégorie',
        name: old?.name ?? '',
        active: old?.active ?? true,
        allowArchive: old != null);
    if (result == null || !mounted) return;
    final list = [...draft!.categories];
    final item = ConfigCategory(old?.id ?? newConfigurationId(), result.name,
        active: result.active);
    if (index == null) {
      list.add(item);
    } else {
      list[index] = item;
    }
    _replace(categories: list);
  }

  Future<void> _unit([int? index]) async {
    final old = index == null ? null : draft!.units[index];
    final result = await _edit('Unité',
        name: old?.name ?? '',
        active: old?.active ?? true,
        allowArchive: old != null);
    if (result == null || !mounted) return;
    final list = [...draft!.units];
    final item = ConfigUnit(
        old?.original ?? 'new:${newConfigurationId()}', result.name,
        active: result.active);
    if (index == null) {
      list.add(item);
    } else {
      list[index] = item;
    }
    _replace(units: list);
  }

  Future<void> _field([int? index]) async {
    final old = index == null ? null : draft!.fields[index];
    final result = await _edit('Champ produit',
        name: old?.name ?? '',
        kind: old?.kind ?? 'text',
        active: old?.active ?? true,
        field: true,
        lockKind: old != null,
        allowArchive: old != null);
    if (result == null || !mounted) return;
    final list = [...draft!.fields];
    final item = ProductField(
        old?.id ?? newConfigurationId(), result.name, result.kind,
        active: result.active);
    if (index == null) {
      list.add(item);
    } else {
      list[index] = item;
    }
    _replace(fields: list);
  }

  Future<void> _validate() async {
    final d = draft!;
    final summary = [
      'Activité : ${activityLabel(d.activity)}',
      'Catégories : ${d.categories.where((c) => c.active).map((c) => c.name).join(', ')}',
      'Unités : ${d.units.where((u) => u.active).map((u) => u.name).join(', ')}',
      'Champs : ${d.fields.where((f) => f.active).map((f) => f.name).join(', ')}',
    ].join('\n\n');
    final accepted = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
              title: const Text('Résumé de la configuration'),
              content: SingleChildScrollView(
                  child: Text(
                      '$summary\n\nLes opérations existantes sont conservées.')),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('Revenir')),
                FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text('Confirmer')),
              ],
            ));
    if (accepted != true || !mounted) return;
    setState(() => saving = true);
    try {
      await repo.save(d);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() => saving = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.toString())));
      }
    }
  }

  Widget _item(String name, bool active, VoidCallback edit,
          {String? subtitle}) =>
      ListTile(
          title: Text(name),
          subtitle: Text([
            if (subtitle != null) subtitle,
            if (!active) 'Archivé'
          ].join(' · ')),
          trailing: IconButton(
              tooltip: 'Modifier',
              onPressed: saving ? null : edit,
              icon: const Icon(Icons.edit_outlined)));

  @override
  Widget build(BuildContext context) {
    final d = draft;
    return PopScope(
        canPop: !widget.setup && !saving,
        child: Scaffold(
          appBar: AppBar(title: const Text('Configuration de l’activité')),
          body: d == null
              ? Center(
                  child: error == null
                      ? const CircularProgressIndicator()
                      : TextButton(
                          onPressed: _load, child: Text('Réessayer : $error')))
              : ListView(padding: const EdgeInsets.all(20), children: [
                  Text(
                      'Choisis ton activité. Les catégories, unités et champs affichés sont liés à ce choix. Tu peux les modifier ou en ajouter.',
                      style: Theme.of(context).textTheme.bodyLarge),
                  const SizedBox(height: 16),
                  DropdownButtonFormField<ActivityProfile>(
                      key: ValueKey(d.activity),
                      initialValue: d.activity,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Activité'),
                      items: [
                        for (final p in ActivityProfile.values)
                          DropdownMenuItem(
                              value: p, child: Text(activityLabel(p)))
                      ],
                      onChanged: saving
                          ? null
                          : (p) {
                              if (p != null) setState(() => _suggest(p));
                            }),
                  const SizedBox(height: 20),
                  Text('Catégories',
                      style: Theme.of(context).textTheme.titleLarge),
                  for (var i = 0; i < d.categories.length; i++)
                    if (!widget.setup || d.categories[i].active)
                      _item(d.categories[i].name, d.categories[i].active,
                          () => _category(i)),
                  TextButton.icon(
                      onPressed: saving ? null : () => _category(),
                      icon: const Icon(Icons.add),
                      label: const Text('Ajouter une catégorie')),
                  const Divider(),
                  Text('Unités', style: Theme.of(context).textTheme.titleLarge),
                  for (var i = 0; i < d.units.length; i++)
                    if (!widget.setup || d.units[i].active)
                      _item(d.units[i].name, d.units[i].active, () => _unit(i)),
                  TextButton.icon(
                      onPressed: saving ? null : () => _unit(),
                      icon: const Icon(Icons.add),
                      label: const Text('Ajouter une unité')),
                  const Divider(),
                  Text('Champs produits',
                      style: Theme.of(context).textTheme.titleLarge),
                  for (var i = 0; i < d.fields.length; i++)
                    if (!widget.setup || d.fields[i].active)
                      _item(
                          d.fields[i].name, d.fields[i].active, () => _field(i),
                          subtitle:
                              d.fields[i].kind == 'text' ? 'Texte' : 'Nombre'),
                  TextButton.icon(
                      onPressed: saving ? null : () => _field(),
                      icon: const Icon(Icons.add),
                      label: const Text('Ajouter un champ')),
                ]),
          bottomNavigationBar: d == null
              ? null
              : SafeArea(
                  minimum: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: saving ? null : _validate,
                        child: const Text('Valider ma configuration'),
                      ),
                    ),
                    if (!widget.setup)
                      TextButton(
                        onPressed:
                            saving ? null : () => Navigator.pop(context, false),
                        child: const Text('Annuler les modifications'),
                      ),
                  ]),
                ),
        ));
  }
}

class _ConfigurationItemDialog extends StatefulWidget {
  const _ConfigurationItemDialog(
      {required this.title,
      required this.name,
      required this.kind,
      required this.active,
      required this.field,
      required this.lockKind,
      required this.allowArchive});
  final String title, name, kind;
  final bool active, field, lockKind, allowArchive;
  @override
  State<_ConfigurationItemDialog> createState() =>
      _ConfigurationItemDialogState();
}

class _ConfigurationItemDialogState extends State<_ConfigurationItemDialog> {
  late final controller = TextEditingController(text: widget.name);
  late String kind = widget.kind;
  late bool active = widget.active;
  String? error;
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
              controller: controller,
              autofocus: true,
              decoration: InputDecoration(labelText: 'Nom', errorText: error)),
          if (widget.field)
            DropdownButtonFormField<String>(
                initialValue: kind,
                decoration: const InputDecoration(labelText: 'Type'),
                items: const [
                  DropdownMenuItem(value: 'text', child: Text('Texte')),
                  DropdownMenuItem(value: 'number', child: Text('Nombre'))
                ],
                onChanged: widget.lockKind
                    ? null
                    : (value) => setState(() => kind = value!)),
          if (widget.allowArchive)
            SwitchListTile(
                title: const Text('Actif'),
                value: active,
                onChanged: (v) => setState(() => active = v)),
        ])),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Annuler')),
          FilledButton(
              onPressed: () {
                final name = controller.text.trim();
                if (name.isEmpty || name.length > 100) {
                  setState(
                      () => error = 'Saisir un nom de 1 à 100 caractères.');
                  return;
                }
                Navigator.pop(
                    context, (name: name, kind: kind, active: active));
              },
              child: const Text('Appliquer')),
        ],
      );
}
