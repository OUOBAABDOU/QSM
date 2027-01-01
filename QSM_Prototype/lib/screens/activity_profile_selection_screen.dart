import 'package:flutter/material.dart';

import '../data/experience_repository.dart';
import '../data/security_repository.dart';

class ActivityProfileSelectionScreen extends StatefulWidget {
  const ActivityProfileSelectionScreen({
    super.key,
    required this.session,
    required this.onProfileSelected,
  });

  final QsmSession session;
  final Function(ActivityProfile) onProfileSelected;

  @override
  State<ActivityProfileSelectionScreen> createState() =>
      _ActivityProfileSelectionScreenState();
}

class _ActivityProfileSelectionScreenState
    extends State<ActivityProfileSelectionScreen> {
  ActivityProfile? _selectedProfile;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Choisis ton activité'),
        automaticallyImplyLeading: false,
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                const Text(
                  'Sélectionne le type d\'activité qui correspond le mieux à ton commerce. Cela configurera automatiquement les catégories, unités et champs pertinents.',
                  style: TextStyle(fontSize: 16),
                ),
                const SizedBox(height: 24),
                ...ActivityProfile.values.map((profile) {
                  final isSelected = _selectedProfile == profile;
                  return Card(
                    margin: const EdgeInsets.only(bottom: 12),
                    color: isSelected
                        ? Theme.of(context).colorScheme.primaryContainer
                        : null,
                    child: ListTile(
                      leading: Icon(
                        _getProfileIcon(profile),
                        color: isSelected
                            ? Theme.of(context).colorScheme.primary
                            : null,
                      ),
                      title: Text(
                        activityLabel(profile),
                        style: TextStyle(
                          fontWeight:
                              isSelected ? FontWeight.bold : FontWeight.normal,
                        ),
                      ),
                      subtitle: Text(_getProfileDescription(profile)),
                      trailing: isSelected
                          ? Icon(
                              Icons.check_circle,
                              color: Theme.of(context).colorScheme.primary,
                            )
                          : const Icon(Icons.radio_button_unchecked),
                      onTap: () {
                        setState(() => _selectedProfile = profile);
                      },
                    ),
                  );
                }),
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _selectedProfile != null
                      ? () {
                          widget.onProfileSelected(_selectedProfile!);
                        }
                      : null,
                  child: const Text('Continuer'),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  IconData _getProfileIcon(ActivityProfile profile) {
    return switch (profile) {
      ActivityProfile.general => Icons.business_outlined,
      ActivityProfile.hardware => Icons.construction_outlined,
      ActivityProfile.retail => Icons.store_outlined,
      ActivityProfile.clothing => Icons.checkroom_outlined,
      ActivityProfile.food => Icons.restaurant_outlined,
      ActivityProfile.services => Icons.support_agent_outlined,
      ActivityProfile.maquis => Icons.local_bar_outlined,
    };
  }

  String _getProfileDescription(ActivityProfile profile) {
    return switch (profile) {
      ActivityProfile.general => 'Usage général, personnalisable',
      ActivityProfile.hardware => 'BTP et matériaux',
      ActivityProfile.retail => 'Commerce de détail',
      ActivityProfile.clothing => 'Habillement et mode',
      ActivityProfile.food => 'Alimentation et restauration',
      ActivityProfile.services => 'Services et prestations',
      ActivityProfile.maquis => 'Bar, boissons et restauration',
    };
  }
}
