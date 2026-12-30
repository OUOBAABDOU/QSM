import 'package:flutter/material.dart';

import '../data/experience_repository.dart';
import '../data/security_repository.dart';

class ExperienceSettingsScreen extends StatefulWidget {
  const ExperienceSettingsScreen({super.key, required this.session});
  final QsmSession session;

  @override
  State<ExperienceSettingsScreen> createState() =>
      _ExperienceSettingsScreenState();
}

class _ExperienceSettingsScreenState extends State<ExperienceSettingsScreen> {
  late final _repo = ExperienceRepository(widget.session);
  late final _load = _repo.profile();
  InstallationProfile? _draft;
  bool _saving = false;

  Future<void> _save() async {
    if (_draft == null || _saving) return;
    setState(() => _saving = true);
    try {
      await _repo.saveProfile(_draft!);
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  void _update(
      {ActivityProfile? activity,
      String? language,
      Set<String>? modules,
      bool? advancedAccess}) {
    final current = _draft!;
    setState(() => _draft = InstallationProfile(
          activity: activity ?? current.activity,
          language: language ?? current.language,
          enabledModules: modules ??
              (advancedAccess == true && !current.advancedAccess
                  ? const {}
                  : current.enabledModules),
          advancedAccess: advancedAccess ?? current.advancedAccess,
        ));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Interface et modules')),
        body: FutureBuilder<InstallationProfile>(
          future: _load,
          builder: (context, snapshot) {
            if (snapshot.hasError)
              return Center(child: Text(snapshot.error.toString()));
            if (!snapshot.hasData)
              return const Center(child: CircularProgressIndicator());
            final draft = _draft ??= snapshot.requireData;
            return ListView(
              padding: const EdgeInsets.all(20),
              children: [
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Activité du commerce'),
                  subtitle: Text(activityLabel(draft.activity)),
                ),
                DropdownButtonFormField<String>(
                  value: draft.language,
                  decoration: const InputDecoration(
                      labelText: 'Langue de l’accueil simplifié'),
                  items: const [
                    DropdownMenuItem(value: 'fr', child: Text('Français')),
                    DropdownMenuItem(value: 'en', child: Text('English')),
                  ],
                  onChanged: (value) => _update(language: value),
                ),
                const SizedBox(height: 16),
                SwitchListTile(
                  title: const Text('Autoriser les fonctions avancées'),
                  subtitle: const Text(
                      'Accès facultatif réservé à la gestion. Le mode simplifié reste disponible.'),
                  value: draft.advancedAccess,
                  onChanged: (value) => _update(advancedAccess: value),
                ),
                if (draft.advancedAccess) ...[
                  const Text('Modules complémentaires du mode avancé'),
                  for (final (id, label) in const [
                    ('sites', 'Chantiers'),
                    ('deliveries', 'Livraisons'),
                    ('advanced-stock', 'Stocks avancés'),
                  ])
                    SwitchListTile(
                      title: Text(label),
                      value: draft.enabledModules.contains(id),
                      onChanged: (enabled) {
                        final modules = {...draft.enabledModules};
                        if (enabled) {
                          modules.add(id);
                        } else {
                          modules.remove(id);
                        }
                        _update(modules: modules);
                      },
                    ),
                ],
                const Text(
                    'Les permissions restent applicables dans les deux modes.'),
                const SizedBox(height: 16),
                FilledButton(
                    onPressed: _saving ? null : _save,
                    child: const Text('Enregistrer')),
              ],
            );
          },
        ),
      );
}
