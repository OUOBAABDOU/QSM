import 'package:flutter/material.dart';
import '../core/share_text.dart';

import '../data/daily_summary_repository.dart';
import '../data/experience_repository.dart';
import '../data/money.dart';
import '../data/product_repository.dart';
import '../data/security_repository.dart';
import '../models/product.dart';
import '../core/theme/qsm_colors.dart';
import '../shared/widgets/qsm_stat_card.dart';
import 'product_units_screen.dart';

String simpleText(String language, String french, String english) =>
    language == 'en' ? english : french;

class SimpleHome extends StatefulWidget {
  const SimpleHome({
    super.key,
    required this.session,
    required this.profile,
    required this.onAction,
  });

  final QsmSession session;
  final InstallationProfile profile;
  final Future<void> Function(String) onAction;

  @override
  State<SimpleHome> createState() => _SimpleHomeState();
}

class _SimpleHomeState extends State<SimpleHome> {
  late Future<DailySummary> _summary =
      DailySummaryRepository(widget.session).load();

  Future<void> _open(String id) async {
    await widget.onAction(id);
    if (mounted) {
      final summary = DailySummaryRepository(widget.session).load();
      setState(() {
        _summary = summary;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    String t(String fr, String en) =>
        simpleText(widget.profile.language, fr, en);
    final maquis = widget.profile.activity == ActivityProfile.maquis;
    final actions = [
      if (session.can('sales.create'))
        (
          'sales',
          maquis ? Icons.local_drink_outlined : Icons.point_of_sale,
          maquis ? t('Vente rapide', 'Quick sale') : t('Vendre', 'Sell')
        ),
      if (session.can('products.manage'))
        (
          'product',
          Icons.add_box_outlined,
          t('Ajouter un produit', 'Add a product')
        ),
      if (session.can('purchases.manage'))
        (
          'purchases',
          Icons.inventory_2_outlined,
          t('Approvisionner', 'Restock')
        ),
      if (session.can('sales.read') || session.can('cash.manage'))
        ('day', Icons.today_outlined, t('Voir ma journée', 'View my day')),
    ];
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 32),
      children: [
        Text(
            t('Bonjour, ${session.displayName}',
                'Hello, ${session.displayName}'),
            style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 6),
        Text(t('Votre activité en un coup d’œil', 'Your business at a glance'),
            style: Theme.of(context).textTheme.bodyLarge),
        const SizedBox(height: 22),
        LayoutBuilder(builder: (context, constraints) {
          final columns = constraints.maxWidth >= 960
              ? 3
              : constraints.maxWidth >= 560
                  ? 2
                  : 1;
          final width = (constraints.maxWidth - (columns - 1) * 12) / columns;
          return Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              for (var index = 0; index < actions.length; index++)
                SizedBox(
                  width: width,
                  child: FilledButton.tonalIcon(
                    onPressed: () => _open(actions[index].$1),
                    icon: Icon(actions[index].$2),
                    label: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 18),
                      child: Text(actions[index].$3),
                    ),
                  ),
                ),
            ],
          );
        }),
        const SizedBox(height: 28),
        Text(t('Aujourd’hui', 'Today'),
            style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 12),
        FutureBuilder<DailySummary>(
          future: _summary,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Text(t('Résumé indisponible', 'Summary unavailable'));
            }
            if (!snapshot.hasData) return const LinearProgressIndicator();
            final data = snapshot.requireData;
            String amount(int value) =>
                '${formatAmount(value)} ${data.currency}';
            final metrics = <(String, String, IconData, QsmTone)>[
              if (data.salesMinor case final value?)
                (
                  t('Chiffre d’affaires', 'Sales today'),
                  amount(value),
                  Icons.point_of_sale_outlined,
                  QsmTone.info
                ),
              if (data.estimatedMarginMinor case final value?)
                (
                  t('Marge estimée', 'Estimated margin'),
                  amount(value),
                  Icons.trending_up,
                  QsmTone.success
                ),
              if (data.receivedMinor case final value?)
                (
                  t('Encaissements', 'Payments received'),
                  amount(value),
                  Icons.payments_outlined,
                  QsmTone.success
                ),
              if (data.stockAlertCount case final value?)
                (
                  t('Alertes de stock', 'Stock alerts'),
                  '$value',
                  Icons.inventory_2_outlined,
                  value == 0 ? QsmTone.success : QsmTone.warning
                ),
              if (data.expiryAlertCount case final value?)
                (
                  t('Lots à surveiller', 'Lots to review'),
                  '$value',
                  Icons.event_busy_outlined,
                  value == 0 ? QsmTone.success : QsmTone.warning
                ),
              if (data.stockValueMinor case final value?)
                (
                  t('Valeur estimée du stock', 'Estimated stock value'),
                  amount(value),
                  Icons.inventory_2_outlined,
                  QsmTone.info
                ),
              if (data.overdueCustomerCreditMinor case final value?)
                (
                  t('Crédits clients en retard', 'Overdue customer credit'),
                  amount(value),
                  Icons.warning_amber_outlined,
                  value == 0 ? QsmTone.success : QsmTone.warning
                ),
              if (data.overdueSupplierInvoiceMinor case final value?)
                (
                  t('Factures fournisseurs en retard', 'Overdue supplier invoices'),
                  amount(value),
                  Icons.receipt_long_outlined,
                  value == 0 ? QsmTone.success : QsmTone.warning
                ),
            ];
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LayoutBuilder(builder: (context, constraints) {
                  final columns =
                      (constraints.maxWidth / 260).floor().clamp(1, 3);
                  final width =
                      (constraints.maxWidth - (columns - 1) * 12) / columns;
                  return Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      for (final (label, value, icon, tone) in metrics)
                        SizedBox(
                          width: width,
                          child: QsmStatCard(
                            label: label,
                            value: value,
                            icon: icon,
                            tone: tone,
                          ),
                        ),
                    ],
                  );
                }),
                if (data.cashBalanceMinor case final value?)
                  Card(
                    margin: const EdgeInsets.only(top: 12),
                    child: ListTile(
                      leading:
                          const Icon(Icons.account_balance_wallet_outlined),
                      title: Text(t('Solde théorique en espèces',
                          'Expected cash balance')),
                      trailing: Text(amount(value)),
                    ),
                  ),
                if (data.expensesMinor case final value?)
                  Card(
                    margin: const EdgeInsets.only(top: 8),
                    child: ListTile(
                      leading: const Icon(Icons.receipt_long_outlined),
                      title: Text(t('Dépenses payées', 'Paid expenses')),
                      trailing: Text(amount(value)),
                    ),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 28),
        Text(t('Autres actions', 'Other actions'),
            style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        Card(
          child: Column(children: [
            if (session.can('stock.read'))
              ListTile(
                  leading: const Icon(Icons.warehouse_outlined),
                  title: Text(t('Mon stock', 'My stock')),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _open('stock')),
            if (session.can('products.manage'))
              ListTile(
                  leading: const Icon(Icons.swap_horiz),
                  title:
                      Text(t('Unités et conversions', 'Units and conversions')),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _open('units')),
            if (session.can('cash.manage'))
              ListTile(
                  leading: const Icon(Icons.payments_outlined),
                  title: Text(
                      t('Caisse et dépenses', 'Cash register and expenses')),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _open('cash')),
            if (session.can('contacts.manage') ||
                session.can('customers.manage'))
              ListTile(
                  leading: const Icon(Icons.contacts_outlined),
                  title: Text(
                      t('Clients et fournisseurs', 'Customers and suppliers')),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _open('contacts')),
            if (session.can('backup.manage'))
              ListTile(
                  leading: const Icon(Icons.backup_outlined),
                  title:
                      Text(t('Sauvegarder ou restaurer', 'Back up or restore')),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _open('backup')),
          ]),
        ),
      ],
    );
  }
}

class SimpleUnitsScreen extends StatefulWidget {
  const SimpleUnitsScreen({super.key, required this.session});
  final QsmSession session;

  @override
  State<SimpleUnitsScreen> createState() => _SimpleUnitsScreenState();
}

class _SimpleUnitsScreenState extends State<SimpleUnitsScreen> {
  late Future<List<Product>> _products = ProductRepository().list();

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Unités et conversions')),
        body: FutureBuilder<List<Product>>(
          future: _products,
          builder: (context, snapshot) {
            if (snapshot.hasError)
              return Center(child: Text('${snapshot.error}'));
            if (!snapshot.hasData)
              return const Center(child: CircularProgressIndicator());
            final products = snapshot.requireData;
            if (products.isEmpty)
              return const Center(child: Text('Ajoutez d’abord un produit.'));
            return ListView(children: [
              for (final product in products)
                ListTile(
                  title: Text(product.name),
                  subtitle: Text('Unité de stock · ${product.unit}'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () async {
                    try {
                      await widget.session.check('products.manage');
                      if (!context.mounted) return;
                      await Navigator.of(context).push(MaterialPageRoute<void>(
                          builder: (_) =>
                              ProductUnitsScreen(product: product)));
                      if (mounted) {
                        setState(() => _products = ProductRepository().list());
                      }
                    } catch (error) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text(error.toString())));
                      }
                    }
                  },
                ),
            ]);
          },
        ),
      );
}

class DailySummaryScreen extends StatefulWidget {
  const DailySummaryScreen(
      {super.key, required this.session, this.language = 'fr'});
  final QsmSession session;
  final String language;

  @override
  State<DailySummaryScreen> createState() => _DailySummaryScreenState();
}

class _DailySummaryScreenState extends State<DailySummaryScreen> {
  late DateTime _day = DateTime.now();
  late Future<DailySummary> _summary = _load();
  Future<DailySummary> _load() =>
      DailySummaryRepository(widget.session).load(day: _day);
  String t(String fr, String en) => simpleText(widget.language, fr, en);

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(t('Résumé journalier', 'Daily summary'))),
        body: FutureBuilder<DailySummary>(
          future: _summary,
          builder: (context, snapshot) {
            if (snapshot.hasError)
              return Center(child: Text(snapshot.error.toString()));
            if (!snapshot.hasData)
              return const Center(child: CircularProgressIndicator());
            final data = snapshot.requireData;
            final lines = [
              if (data.salesMinor case final value?)
                (t('Chiffre des ventes', 'Sales total'), value),
              if (data.receivedMinor case final value?)
                (t('Encaissements', 'Payments received'), value),
              if (data.refundMinor case final value?)
                (t('Remboursements', 'Refunds'), value),
              if (data.expensesMinor case final value?)
                (t('Dépenses payées', 'Paid expenses'), value),
              if (data.personalExpensesMinor case final value?)
                (
                  t('Dépenses personnelles payées', 'Paid personal expenses'),
                  value
                ),
              if (data.cashBalanceMinor case final value?)
                (t('Solde espèces théorique', 'Expected cash balance'), value),
              if (data.stockValueMinor case final value?)
                (t('Valeur estimée du stock', 'Estimated stock value'), value),
              if (data.overdueCustomerCreditMinor case final value?)
                (t('Crédits clients en retard', 'Overdue customer credit'), value),
              if (data.overdueSupplierInvoiceMinor case final value?)
                (t('Factures fournisseurs en retard', 'Overdue supplier invoices'), value),
              if (data.estimatedMarginMinor case final value?)
                (
                  t('Marge estimée avant retours et taxes',
                      'Estimated margin before returns and tax'),
                  value
                ),
            ];
            String amount(int value) =>
                '${formatAmount(value)} ${data.currency}';
            return ListView(
              padding: const EdgeInsets.all(20),
              children: [
                OutlinedButton.icon(
                  icon: const Icon(Icons.calendar_today_outlined),
                  label: Text(
                      MaterialLocalizations.of(context).formatFullDate(_day)),
                  onPressed: () async {
                    final date = await showDatePicker(
                        context: context,
                        initialDate: _day,
                        firstDate: DateTime(2000),
                        lastDate: DateTime.now());
                    if (date != null && mounted) {
                      setState(() {
                        _day = date;
                        _summary = _load();
                      });
                    }
                  },
                ),
                if (data.saleCount case final count?)
                  ListTile(
                      title: Text(t('Nombre de ventes', 'Number of sales')),
                      trailing: Text('$count')),
                if (data.stockAlertCount case final count?)
                  ListTile(
                    leading: Icon(count > 0
                        ? Icons.warning_amber_outlined
                        : Icons.check_circle_outline),
                    title: Text(t('Articles sous le seuil', 'Items at or below minimum stock')),
                    trailing: Text('$count'),
                  ),
                if (data.expiryAlertCount case final count?)
                  ListTile(
                    leading: Icon(count > 0
                        ? Icons.event_busy_outlined
                        : Icons.check_circle_outline),
                    title: Text(t('Lots périmés ou proches de la date',
                        'Expired or soon-to-expire lots')),
                    trailing: Text('$count'),
                  ),
                for (final (label, value) in lines)
                  Card(
                      child: ListTile(
                          title: Text(label), trailing: Text(amount(value)))),
                if ((data.missingCostLines ?? 0) > 0)
                  Text(t(
                      'Marge indisponible, des lignes ne comportent pas de coût historisé.',
                      'Margin unavailable because some lines have no recorded cost.')),
                if (widget.session.can('reports.export'))
                  FilledButton.icon(
                    icon: const Icon(Icons.share_outlined),
                    label: Text(t('Partager le résumé', 'Share summary')),
                    onPressed: () async {
                      try {
                        await widget.session.check('reports.export');
                        if (data.estimatedMarginMinor != null) {
                          await widget.session.check('reports.financial.read');
                        }
                        if (!context.mounted) return;
                        final text = [
                          MaterialLocalizations.of(context)
                              .formatFullDate(_day),
                          if (data.saleCount case final count?)
                            '${t('Nombre de ventes', 'Number of sales')} · $count',
                          if (data.stockAlertCount case final count?)
                            '${t('Articles sous le seuil', 'Items at or below minimum stock')} · $count',
                          if (data.expiryAlertCount case final count?)
                            '${t('Lots périmés ou proches de la date', 'Expired or soon-to-expire lots')} · $count',
                          for (final (label, value) in lines)
                            '$label · ${amount(value)}',
                        ].join('\n');
                        final shared = await shareOrCopyText(text);
                        if (!shared && context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                              content:
                                  Text(t('Résumé copié', 'Summary copied'))));
                        }
                      } catch (error) {
                        if (context.mounted)
                          ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text(error.toString())));
                      }
                    },
                  ),
              ],
            );
          },
        ),
      );
}
