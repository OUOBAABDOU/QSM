import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qsm/core/format/qsm_money_formatter.dart';
import 'package:qsm/core/theme/qsm_colors.dart';
import 'package:qsm/core/theme/qsm_theme.dart';
import 'package:qsm/shared/widgets/adaptive_scaffold.dart';
import 'package:qsm/shared/widgets/qsm_stat_card.dart';
import 'package:qsm/shared/widgets/sync_status_badge.dart';

void main() {
  test('Les montants en FCFA gardent leurs centièmes exacts', () {
    expect(QsmMoneyFormatter.formatMinor(245000000),
        '2\u202F450\u202F000\u00A0FCFA');
    expect(
        QsmMoneyFormatter.formatMinor(-1234550), '−12\u202F345,50\u00A0FCFA');
    expect(QsmMoneyFormatter.formatMinor(1), '0,01\u00A0FCFA');
    expect(
      QsmMoneyFormatter.formatMinor(9000000000000000001),
      '90\u202F000\u202F000\u202F000\u202F000\u202F000,01\u00A0FCFA',
    );
  });

  test('Les couleurs des états restent lisibles sur leur fond', () {
    for (final tone in QsmTone.values) {
      final contrast = (tone.background.computeLuminance() + .05) /
          (tone.foreground.computeLuminance() + .05);
      expect(contrast, greaterThanOrEqualTo(4.5));
    }
  });

  testWidgets('Menu mobile, barre Windows et raccourci clavier',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 820);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    var selected = 'accueil';
    var shortcutInvoked = false;

    await tester.pumpWidget(MaterialApp(
      theme: QsmTheme.light.copyWith(platform: TargetPlatform.windows),
      locale: const Locale('fr', 'BF'),
      supportedLocales: const [Locale('fr', 'BF'), Locale('fr')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: StatefulBuilder(
        builder: (context, setState) => AdaptiveScaffold(
          title: const Text('QSM'),
          destinations: const [
            QsmDestination(id: 'accueil', label: 'Accueil', icon: Icons.home),
            QsmDestination(
                id: 'stocks', label: 'Stocks', icon: Icons.inventory),
            QsmDestination(
                id: 'ventes', label: 'Ventes', icon: Icons.shopping_cart),
            QsmDestination(
                id: 'livraisons', label: 'Livrer', icon: Icons.local_shipping),
            QsmDestination(id: 'achats', label: 'Achats', icon: Icons.receipt),
            QsmDestination(
                id: 'rapports', label: 'Rapports', icon: Icons.bar_chart),
          ],
          selectedDestinationId: selected,
          onDestinationSelected: (id) => setState(() => selected = id),
          windowsShortcuts: {
            const SingleActivator(LogicalKeyboardKey.keyK, control: true): () =>
                shortcutInvoked = true,
          },
          body: ListView(
            padding: const EdgeInsets.all(12),
            children: [
              const QsmStatCard(
                label: 'Ventes nettes',
                value: '2\u202F450\u202F000\u00A0FCFA',
                icon: Icons.point_of_sale,
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  const SyncStatusBadge.connection(QsmConnectionStatus.offline),
                  const SyncStatusBadge.operation(QsmSyncStatus.pending),
                  const SyncStatusBadge.operation(QsmSyncStatus.synchronized),
                  const SyncStatusBadge.operation(QsmSyncStatus.conflict),
                  const QsmDataScopeBadge.local(),
                  QsmDataScopeBadge.consolidated(
                      asOf: DateTime.utc(2026, 12, 9)),
                ],
              ),
            ],
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);
    expect(find.text('Ventes nettes'), findsOneWidget);
    for (final label in [
      'Hors ligne',
      'En attente sync',
      'Synchronisé',
      'Conflit à valider',
      'Données de ce poste',
    ]) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.textContaining('Données consolidées'), findsOneWidget);

    await tester.tap(find.text('Menu'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rapports'));
    await tester.pumpAndSettle();
    expect(selected, 'rapports');
    expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        4);

    tester.view.physicalSize = const Size(1366, 900);
    await tester.pumpAndSettle();
    final rail = tester.widget<NavigationRail>(find.byType(NavigationRail));
    expect(rail.extended, isTrue);
    expect(rail.selectedIndex, 5);
    expect(find.byType(NavigationBar), findsNothing);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(shortcutInvoked, isTrue);
    expect(tester.takeException(), isNull);
  });
}
