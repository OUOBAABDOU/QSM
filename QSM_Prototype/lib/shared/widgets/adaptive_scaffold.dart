import 'package:flutter/material.dart';

@immutable
class QsmDestination {
  const QsmDestination({
    required this.id,
    required this.label,
    required this.icon,
    this.selectedIcon,
    this.mobileLabel,
  });

  final String id;
  final String label;
  final IconData icon;
  final IconData? selectedIcon;
  final String? mobileLabel;
}

/// The caller supplies permitted destinations and owns navigation and session checks.
class AdaptiveScaffold extends StatelessWidget {
  const AdaptiveScaffold({
    super.key,
    required this.title,
    required this.destinations,
    required this.selectedDestinationId,
    required this.onDestinationSelected,
    required this.body,
    this.actions = const [],
    this.windowsShortcuts = const {},
  });

  static const railBreakpoint = 800.0;
  static const extendedRailBreakpoint = 800.0;
  static const mobileDestinationLimit = 5;

  final Widget title;
  final List<QsmDestination> destinations;
  final String selectedDestinationId;
  final ValueChanged<String> onDestinationSelected;
  final Widget body;
  final List<Widget> actions;
  final Map<ShortcutActivator, VoidCallback> windowsShortcuts;

  @override
  Widget build(BuildContext context) {
    assert(destinations.map((item) => item.id).toSet().length ==
        destinations.length);
    final selected =
        destinations.indexWhere((item) => item.id == selectedDestinationId);
    final surface = LayoutBuilder(builder: (context, constraints) {
      final extended = constraints.maxWidth >= extendedRailBreakpoint;
      final rail =
          constraints.maxWidth >= railBreakpoint && destinations.length > 1;
      return Scaffold(
        appBar: AppBar(title: title, actions: actions),
        body: Row(
          children: [
            if (rail)
              NavigationRail(
                extended: extended,
                scrollable: true,
                minWidth: 80,
                minExtendedWidth: 220,
                labelType: extended
                    ? NavigationRailLabelType.none
                    : NavigationRailLabelType.all,
                selectedIndex: selected < 0 ? null : selected,
                onDestinationSelected: (index) =>
                    onDestinationSelected(destinations[index].id),
                destinations: [
                  for (final item in destinations)
                    NavigationRailDestination(
                      icon: Icon(item.icon),
                      selectedIcon: Icon(item.selectedIcon ?? item.icon),
                      label: Text(extended
                          ? item.label
                          : item.mobileLabel ?? item.label),
                    ),
                ],
              ),
            Expanded(key: const ValueKey('qsm-content'), child: body),
          ],
        ),
        bottomNavigationBar: !rail && destinations.length > 1
            ? _mobileBar(context, selected)
            : null,
      );
    });
    if (Theme.of(context).platform != TargetPlatform.windows ||
        windowsShortcuts.isEmpty) {
      return surface;
    }
    return CallbackShortcuts(
      bindings: windowsShortcuts,
      child: Focus(autofocus: true, child: surface),
    );
  }

  Widget _mobileBar(BuildContext context, int selected) {
    final overflow = destinations.length > mobileDestinationLimit;
    final count = overflow ? mobileDestinationLimit - 1 : destinations.length;
    final index = selected < 0 ? 0 : (selected >= count ? count : selected);
    return NavigationBar(
      selectedIndex: index,
      onDestinationSelected: (position) {
        if (position < count) {
          onDestinationSelected(destinations[position].id);
        } else {
          _showMore(context, destinations.skip(count));
        }
      },
      destinations: [
        for (final item in destinations.take(count))
          NavigationDestination(
            icon: Icon(item.icon),
            selectedIcon: Icon(item.selectedIcon ?? item.icon),
            label: item.mobileLabel ?? item.label,
            tooltip: item.label,
          ),
        if (overflow)
          const NavigationDestination(
            icon: Icon(Icons.menu),
            label: 'Menu',
            tooltip: 'Autres modules',
          ),
      ],
    );
  }

  Future<void> _showMore(
      BuildContext context, Iterable<QsmDestination> items) async {
    final destinations = items.toList(growable: false);
    final id = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (sheet) => SafeArea(
        top: false,
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final item in destinations)
              ListTile(
                leading: Icon(item.icon),
                title: Text(item.label),
                selected: item.id == selectedDestinationId,
                onTap: () => Navigator.pop(sheet, item.id),
              ),
          ],
        ),
      ),
    );
    if (id != null && context.mounted) onDestinationSelected(id);
  }
}
