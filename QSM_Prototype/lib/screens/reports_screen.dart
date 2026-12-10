import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import '../core/format/qsm_money_formatter.dart';
import '../data/security_repository.dart';
import '../data/stock_repository.dart';
import '../features/dashboard/presentation/dashboard_metrics.dart';
import '../reporting/export/csv_report_exporter.dart';
import '../reporting/models/report_models.dart';
import '../reporting/repositories/sqlite_reporting_source.dart';
import '../reporting/services/dashboard_service.dart';
import '../shared/widgets/sync_status_badge.dart';
import '../widgets/save_dialog.dart';
import '../widgets/workflow_widgets.dart';

typedef _ReportData = (
  DashboardReport,
  int?,
  List<DatabaseRow>,
  List<DatabaseRow>
);

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key, required this.session});
  final QsmSession session;

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  late final _source = SqliteReportingSource(widget.session);
  late DateTime _from =
      DateUtils.dateOnly(DateTime.now().subtract(const Duration(days: 29)));
  late DateTime _last = DateUtils.dateOnly(DateTime.now());
  String? _location;

  String _date(DateTime date) => date.toIso8601String().substring(0, 10);
  DateRange get _period => DateRange(
      from: _from,
      toExclusive: DateTime(_last.year, _last.month, _last.day + 1));

  Future<_ReportData> _load() => (
        DashboardService(_source).loadDashboard(
            period: _period,
            currencyCode: SqliteReportingSource.currency,
            locationId: _location),
        _source.expenses(_period, _location),
        _source.movements(_period, _location),
        StockRepository().locations(),
      ).wait;

  @override
  Widget build(BuildContext context) => WorkflowPage<_ReportData>(
        title: 'Tableau de bord et rapports',
        load: _load,
        content: (context, data, reload) {
          final (report, expenses, movements, locations) = data;
          final sales = report.sales;
          final previous = report.previousSales;
          final variation = sales != null && previous != null
              ? DashboardService.salesVariationPercent(sales, previous)
              : null;
          return workflowList([
            workflowAction('Période et emplacement', Icons.filter_list,
                () => _filters(context, locations, reload)),
            if (report.bestSellers != null &&
                widget.session.can('reports.export'))
              workflowAction('Exporter les ventes CSV', Icons.download,
                  () => _export(context)),
          ], [
            Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const QsmDataScopeBadge.local(),
                Text(
                  'Du ${MaterialLocalizations.of(context).formatShortDate(_from)} '
                  'au ${MaterialLocalizations.of(context).formatShortDate(_last)}',
                ),
                Text(
                  locations
                          .where((row) => row['id'] == _location)
                          .firstOrNull?['name'] as String? ??
                      'Tous les emplacements',
                ),
              ],
            ),
            const SizedBox(height: 12),
            DashboardMetricGrid(
              metrics: DashboardMetric.fromReport(
                report,
                expensesMinor: expenses,
                salesVariationPercent: variation,
              ),
            ),
            if (report.bestSellers case final List<ProductSalesRow> rows
                when rows.isNotEmpty) ...[
              const Divider(),
              Text('Produits vendus',
                  style: Theme.of(context).textTheme.titleMedium),
              for (final row in rows)
                ListTile(
                    title: Text(row.productName),
                    subtitle: Text(quantityText(row.quantityMinor /
                        SqliteReportingSource.quantityScale)),
                    trailing: Text(QsmMoneyFormatter.formatMinor(
                      row.salesAmountMinor,
                      currencyCode: row.currencyCode,
                    ))),
            ],
            const Divider(),
            Text('Alertes de stock',
                style: Theme.of(context).textTheme.titleMedium),
            if (report.stockAlerts?.isEmpty ?? true)
              const ListTile(title: Text('Aucune alerte sur les seuils.')),
            for (final row in report.stockAlerts ?? <StockAlertRow>[])
              ListTile(
                title: Text('${row.productName} · ${row.locationName}'),
                subtitle: Text(
                    'Disponible ${quantityText(row.availableQuantityMinor / SqliteReportingSource.quantityScale)} ${row.unit}'),
              ),
            if (movements.isNotEmpty) ...[
              const Divider(),
              Text('Mouvements de stock',
                  style: Theme.of(context).textTheme.titleMedium),
              for (final row in movements)
                ListTile(
                    title: Text(row['movement_type'] as String),
                    trailing: Text(
                        "${quantityText(row['quantity'] as num)} ${row['unit']}")),
            ],
          ]);
        },
      );

  Future<void> _filters(BuildContext context, List<DatabaseRow> locations,
      VoidCallback reload) async {
    var first = _date(_from), last = _date(_last);
    var at = _location;
    if (await workflowForm(context, 'Période et emplacement', [
      workflowText('Début (AAAA-MM-JJ)', (value) => first = value,
          required: true, initial: first),
      workflowText('Fin incluse (AAAA-MM-JJ)', (value) => last = value,
          required: true, initial: last),
      workflowSelect(
          'Emplacement',
          rowOptions(locations, (row) => row['name'] as String),
          (value) => at = value,
          initial: at,
          emptyLabel: 'Tous les emplacements'),
    ], () async {
      final a = DateTime.tryParse(first), b = DateTime.tryParse(last);
      if (a == null ||
          b == null ||
          _date(a) != first ||
          _date(b) != last ||
          b.isBefore(a)) {
        throw ArgumentError('Choisir une période valide.');
      }
      _from = a;
      _last = b;
      _location = at;
    }, submitLabel: 'Appliquer')) reload();
  }

  Future<void> _export(BuildContext context) async {
    try {
      await widget.session.check('reports.export');
      final rows = await _source.loadBestSellers(
          period: _period, locationId: _location, limit: 100000);
      if (rows == null)
        throw StateError(
            'Le rapport des ventes nécessite les droits financiers.');
      final documents = await getApplicationDocumentsDirectory();
      final folder = await Directory(path.join(documents.path, 'rapports'))
          .create(recursive: true);
      final file = File(path.join(
          folder.path, 'ventes-${DateTime.now().millisecondsSinceEpoch}.csv'));
      await file.writeAsBytes(
          CsvReportExporter.utf8Bytes(CsvReportExporter.salesCsv(rows)),
          flush: true);
      if (context.mounted)
        await workflowDetails(
            context, 'Rapport CSV enregistré', [SelectableText(file.path)]);
    } catch (error) {
      workflowError(context, error);
    }
  }
}
