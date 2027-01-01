import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import '../core/format/qsm_money_formatter.dart';
import '../data/experience_repository.dart';
import '../data/security_repository.dart';
import '../data/stock_repository.dart';
import '../data/stock_traceability.dart';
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
  List<DatabaseRow>,
  List<_DailySales>,
  List<_ProfitRow>,
  _ConsignmentSummary,
  List<DatabaseRow>
);

typedef _RankedProductRow = ({
  String name,
  String detail,
  int amountMinor,
  String currencyCode,
  Uint8List? imageBytes,
});

typedef _DailySales = ({DateTime day, int amountMinor});
typedef _ProfitRow = ({String productName, int marginMinor});
typedef _ConsignmentSummary = ({
  int collected,
  int cashReturned,
  int creditGranted,
  int writeoff,
});

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key, required this.session});
  final QsmSession session;

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  late final _source = SqliteReportingSource(widget.session);
  late final _experienceRepo = ExperienceRepository(widget.session);
  late DateTime _from =
      DateUtils.dateOnly(DateTime.now().subtract(const Duration(days: 29)));
  late DateTime _last = DateUtils.dateOnly(DateTime.now());
  String? _location;
  ActivityProfile? _activityProfile;
  String _currencyCode = 'XOF';

  String _date(DateTime date) => date.toIso8601String().substring(0, 10);
  DateRange get _period => DateRange(
      from: _from,
      toExclusive: DateTime(_last.year, _last.month, _last.day + 1));

  bool _shouldShowProductImages() {
    return _activityProfile != null &&
        [ActivityProfile.maquis, ActivityProfile.food, ActivityProfile.retail]
            .contains(_activityProfile);
  }

  Future<_ReportData> _load() async {
    final profile = await _experienceRepo.profile();
    _activityProfile = profile.activity;
    _currencyCode = await _source.currencyCode();
    return (
      DashboardService(_source).loadDashboard(
          period: _period,
          currencyCode: _currencyCode,
          locationId: _location),
      _source.expenses(_period, _location),
      _source.movements(_period, _location),
      StockRepository().locations(),
      _loadDailySales(),
      _loadProfitability(),
      _loadConsignments(),
      _loadExpiryAlerts(),
    ).wait;
  }

  Future<List<DatabaseRow>> _loadExpiryAlerts() async {
    if (!widget.session.can('stock.read')) return const [];
    return StockTraceability(widget.session).expiries(locationId: _location);
  }

  String _expiryStatus(Object? value) {
    final expiry = DateTime.tryParse(value?.toString() ?? '');
    if (expiry == null) return 'Date à vérifier';
    final today = DateTime.now();
    final days = DateTime(expiry.year, expiry.month, expiry.day)
        .difference(DateTime(today.year, today.month, today.day))
        .inDays;
    if (days < 0) return 'Périmé depuis ${-days} jour(s)';
    if (days == 0) return 'Expire aujourd’hui';
    return 'Expire dans $days jour(s)';
  }

  Future<List<_DailySales>> _loadDailySales() async {
    if (!widget.session.can('reports.financial.read')) return const [];
    await widget.session.check('reports.financial.read');
    final today = DateUtils.dateOnly(DateTime.now());
    final first = today.subtract(const Duration(days: 6));
    final exclusive = today.add(const Duration(days: 1));
    final start = _date(first), end = _date(exclusive);
    final rows = await widget.session.repository.db.rawQuery('''
      SELECT substr(COALESCE(validated_at, document_date), 1, 10) AS day,
        COALESCE(SUM(CAST(ROUND((grand_total - consignment_total) * 100) AS INTEGER)), 0) AS amount
      FROM sales_documents
      WHERE document_type = 'SALE' AND status = 'VALIDATED'
        AND substr(COALESCE(validated_at, document_date), 1, 10) >= ?
        AND substr(COALESCE(validated_at, document_date), 1, 10) < ?
        AND (? IS NULL OR location_id = ?)
      GROUP BY day
    ''', [start, end, _location, _location]);
    final amounts = {
      for (final row in rows) row['day'] as String: row['amount'] as int,
    };
    return [
      for (var offset = 0; offset < 7; offset++)
        (
          day: first.add(Duration(days: offset)),
          amountMinor: amounts[_date(first.add(Duration(days: offset)))] ?? 0,
        ),
    ];
  }

  Future<List<_ProfitRow>> _loadProfitability() async {
    if (!widget.session.can('reports.financial.read')) return const [];
    await widget.session.check('reports.financial.read');
    final rows = await widget.session.repository.db.rawQuery('''
      WITH returns AS (
        SELECT r.sale_line_id,
          SUM(CAST(ROUND(r.quantity *
            ((l.line_subtotal - l.line_discount) / NULLIF(l.quantity, 0) - l.unit_cost_at_sale)
            * 100) AS INTEGER)) AS margin_minor
        FROM sale_returns r
        JOIN sales_document_lines l ON l.id = r.sale_line_id
        JOIN sales_documents d ON d.id = l.document_id
        WHERE substr(r.created_at, 1, 10) >= ? AND substr(r.created_at, 1, 10) < ?
          AND (? IS NULL OR d.location_id = ?)
          AND l.unit_cost_at_sale IS NOT NULL
        GROUP BY r.sale_line_id
      )
      SELECT p.name,
        CAST(ROUND(SUM(CASE WHEN l.unit_cost_at_sale IS NULL THEN 0
          ELSE l.line_subtotal - l.line_discount - l.quantity * l.unit_cost_at_sale
        END) * 100) AS INTEGER) - COALESCE(SUM(r.margin_minor), 0) AS margin_minor,
        SUM(CASE WHEN l.unit_cost_at_sale IS NULL THEN 1 ELSE 0 END) AS missing_costs
      FROM sales_document_lines l
      JOIN sales_documents d ON d.id = l.document_id
      JOIN products p ON p.id = l.product_id
      LEFT JOIN returns r ON r.sale_line_id = l.id
      WHERE d.document_type = 'SALE' AND d.status = 'VALIDATED'
        AND substr(COALESCE(d.validated_at, d.document_date), 1, 10) >= ?
        AND substr(COALESCE(d.validated_at, d.document_date), 1, 10) < ?
        AND (? IS NULL OR d.location_id = ?)
      GROUP BY p.id, p.name
      HAVING missing_costs = 0
      ORDER BY margin_minor DESC, p.name
      LIMIT 5
    ''', [
      _date(_from),
      _date(_last.add(const Duration(days: 1))),
      _location,
      _location,
      _date(_from),
      _date(_last.add(const Duration(days: 1))),
      _location,
      _location,
    ]);
    return [
      for (final row in rows)
        (
          productName: row['name'] as String,
          marginMinor: row['margin_minor'] as int,
        ),
    ];
  }

  Future<_ConsignmentSummary> _loadConsignments() async {
    if (!widget.session.can('sales.read')) {
      return (collected: 0, cashReturned: 0, creditGranted: 0, writeoff: 0);
    }
    await widget.session.check('sales.read');
    final db = widget.session.repository.db;
    final start = _date(_from), end = _date(_last.add(const Duration(days: 1)));
    final collected = (await db.rawQuery('''
      SELECT COALESCE(SUM(CAST(ROUND(d.consignment_total * 100) AS INTEGER)),0) AS amount
      FROM sales_documents d WHERE d.document_type = 'SALE' AND d.status = 'VALIDATED'
        AND substr(COALESCE(d.validated_at,d.document_date),1,10) >= ?
        AND substr(COALESCE(d.validated_at,d.document_date),1,10) < ?
        AND (? IS NULL OR d.location_id = ?)
    ''', [start, end, _location, _location])).single['amount'] as int;
    final cashReturned = (await db.rawQuery('''
      SELECT COALESCE((SELECT SUM(t.amount_minor) FROM cash_transactions t
        LEFT JOIN sales_documents d ON d.id = t.sale_id
        WHERE t.transaction_type = 'refund' AND t.reference = 'CONSIGNE'
          AND date(t.created_at,'localtime') >= ? AND date(t.created_at,'localtime') < ?
          AND (? IS NULL OR d.location_id = ?)),0)
        + COALESCE((SELECT SUM(r.amount_minor) FROM sale_consignment_returns r
          JOIN sale_consignment_lines c ON c.id = r.consignment_line_id
          JOIN sales_document_lines l ON l.id = c.sale_line_id
          JOIN sales_documents d ON d.id = l.document_id
          WHERE r.store_id IS NOT NULL AND r.settlement = 'cash'
            AND date(r.created_at,'localtime') >= ? AND date(r.created_at,'localtime') < ?
            AND (? IS NULL OR d.location_id = ?)),0) AS amount
    ''', [start, end, _location, _location, start, end, _location, _location])).single['amount'] as int;
    final creditGranted = (await db.rawQuery('''
      SELECT
        COALESCE((SELECT SUM(r.amount_minor) FROM sale_consignment_returns r
          JOIN sale_consignment_lines c ON c.id = r.consignment_line_id
          JOIN sales_document_lines l ON l.id = c.sale_line_id
          JOIN sales_documents d ON d.id = l.document_id
          WHERE r.settlement = 'account' AND r.account_entry_id IS NOT NULL
            AND date(r.created_at,'localtime') >= ? AND date(r.created_at,'localtime') < ?
            AND (? IS NULL OR d.location_id = ?)),0)
        + COALESCE((SELECT SUM(-e.signed_minor) FROM qsm_store_customer_entries e
          JOIN sales_documents d ON d.id = e.sale_id
          WHERE e.description = 'Consigne rendue · crédit'
            AND date(e.recorded_at,'localtime') >= ? AND date(e.recorded_at,'localtime') < ?
            AND (? IS NULL OR d.location_id = ?)),0) AS amount
    ''', [start, end, _location, _location, start, end, _location, _location])).single['amount'] as int;
    final writeoff = (await db.rawQuery('''
      SELECT
        COALESCE((SELECT SUM(r.amount_minor) FROM sale_consignment_returns r
          JOIN sale_consignment_lines c ON c.id = r.consignment_line_id
          JOIN sales_document_lines l ON l.id = c.sale_line_id
          JOIN sales_documents d ON d.id = l.document_id
          WHERE r.settlement = 'writeoff'
            AND date(r.created_at,'localtime') >= ? AND date(r.created_at,'localtime') < ?
            AND (? IS NULL OR d.location_id = ?)),0)
        + COALESCE((SELECT SUM(-e.signed_minor) FROM qsm_store_customer_entries e
          JOIN sales_documents d ON d.id = e.sale_id
          WHERE e.description = 'Consigne déduite · impayé'
            AND date(e.recorded_at,'localtime') >= ? AND date(e.recorded_at,'localtime') < ?
            AND (? IS NULL OR d.location_id = ?)),0) AS amount
    ''', [start, end, _location, _location, start, end, _location, _location])).single['amount'] as int;
    return (collected: collected, cashReturned: cashReturned,
        creditGranted: creditGranted, writeoff: writeoff);
  }

  @override
  Widget build(BuildContext context) => WorkflowPage<_ReportData>(
        title: 'Tableau de bord et rapports',
        load: _load,
        content: (context, data, reload) {
          final (
            report,
            expenses,
            movements,
            locations,
            dailySales,
            profitRows,
            consignments,
            expiryAlerts
          ) = data;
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
            if (consignments.collected > 0 || consignments.cashReturned > 0 ||
                consignments.creditGranted > 0 || consignments.writeoff > 0) ...[
              const SizedBox(height: 12),
              Card(child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Suivi des consignes', style: Theme.of(context).textTheme.titleMedium),
                  ListTile(contentPadding: EdgeInsets.zero, title: const Text('Consignes facturées'), trailing: Text(QsmMoneyFormatter.formatMinor(consignments.collected, currencyCode: _currencyCode))),
                  ListTile(contentPadding: EdgeInsets.zero, title: const Text('Remboursées en argent'), trailing: Text(QsmMoneyFormatter.formatMinor(consignments.cashReturned, currencyCode: _currencyCode))),
                  ListTile(contentPadding: EdgeInsets.zero, title: const Text('Crédits clients créés'), trailing: Text(QsmMoneyFormatter.formatMinor(consignments.creditGranted, currencyCode: _currencyCode))),
                  ListTile(contentPadding: EdgeInsets.zero, title: const Text('Consignes déduites des impayés'), trailing: Text(QsmMoneyFormatter.formatMinor(consignments.writeoff, currencyCode: _currencyCode))),
                ]),
              )),
            ],
            if (dailySales.isNotEmpty) ...[
              const SizedBox(height: 20),
              _SevenDaySalesChart(
                  rows: dailySales, currencyCode: _currencyCode),
            ],
            if (report.bestSellers case final List<ProductSalesRow> rows
                when rows.isNotEmpty) ...[
              const SizedBox(height: 20),
              _RankedProductsCard(
                title: 'Top 5 · produits vendus',
                showImages: _shouldShowProductImages(),
                rows: [
                  for (final row in rows.take(5))
                    (
                      name: row.productName,
                      detail: quantityText(row.quantityMinor /
                          SqliteReportingSource.quantityScale),
                      amountMinor: row.salesAmountMinor,
                      currencyCode: row.currencyCode,
                      imageBytes: row.imageBytes,
                    ),
                ],
              ),
            ],
            if (profitRows.isNotEmpty) ...[
              const SizedBox(height: 12),
              _RankedProductsCard(
                title: 'Top 5 · produits les plus rentables',
                showImages: _shouldShowProductImages(),
                rows: [
                  for (final row in profitRows)
                    (
                      name: row.productName,
                      detail: 'Marge calculée sur le coût enregistré',
                      amountMinor: row.marginMinor,
                      currencyCode: _currencyCode,
                      imageBytes: null,
                    ),
                ],
              ),
            ] else if (widget.session.can('reports.financial.read'))
              const ListTile(
                leading: Icon(Icons.info_outline),
                title: Text('Rentabilité non disponible'),
                subtitle: Text(
                    'Les produits sans coût enregistré ne sont pas classés.'),
              ),
            const Divider(),
            Text('Alertes de stock',
                style: Theme.of(context).textTheme.titleMedium),
            if (report.stockAlerts?.isEmpty ?? true)
              const ListTile(title: Text('Aucune alerte sur les seuils.')),
            for (final row in report.stockAlerts ?? <StockAlertRow>[])
              Card(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ListTile(
                        title: Text('${row.productName} · ${row.locationName}'),
                        subtitle: Text(
                            'Disponible ${quantityText(row.availableQuantityMinor / SqliteReportingSource.quantityScale)} ${row.unit} · seuil ${quantityText(row.minimumQuantityMinor / SqliteReportingSource.quantityScale)} ${row.unit}'),
                        leading: Icon(
                          row.availableQuantityMinor <= 0
                              ? Icons.error_outline
                              : Icons.warning_amber_rounded,
                          color: row.availableQuantityMinor <= 0
                              ? const Color(0xFFDC2626)
                              : const Color(0xFFF59E0B),
                        ),
                      ),
                      if (row.availableQuantityMinor <=
                          row.minimumQuantityMinor)
                        Align(
                          alignment: Alignment.centerRight,
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                            child: FilledButton.tonalIcon(
                              onPressed: () => _restock(context, row, reload),
                              icon: const Icon(Icons.add_box_outlined),
                              label: const Text('Réapprovisionner'),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            const Divider(),
            Text('Lots périmés ou proches de la date',
                style: Theme.of(context).textTheme.titleMedium),
            if (expiryAlerts.isEmpty)
              const ListTile(title: Text('Aucun lot à surveiller.')),
            for (final row in expiryAlerts)
              ListTile(
                leading: const Icon(Icons.event_busy_outlined),
                title: Text('${row['lot_number']} · ${row['product_name']}'),
                subtitle: Text(
                    '${row['location_name']} · ${row['expiry_date']} · ${_expiryStatus(row['expiry_date'])}'),
                trailing: Text(
                    '${quantityText(row['quantity'] as num)} ${row['unit']}'),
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

  Future<void> _restock(
      BuildContext context, StockAlertRow row, VoidCallback reload) async {
    var quantity = ((row.minimumQuantityMinor - row.availableQuantityMinor) /
            SqliteReportingSource.quantityScale)
        .ceilToDouble();
    if (quantity <= 0) quantity = 1;
    var reference = '';
    var note = '';
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => SaveDialog(
        title: 'Réapprovisionner ${row.productName}',
        submitLabel: 'Enregistrer l’entrée',
        permission: 'stock.adjust',
        onSave: () => StockRepository().receive(
          productId: row.productId,
          locationId: row.locationId,
          quantity: quantity,
          reference: reference.trim().isEmpty ? null : reference.trim(),
          note: note.trim().isEmpty ? null : note.trim(),
          actor: widget.session,
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            Text('Emplacement · ${row.locationName}'),
            TextFormField(
              initialValue: quantityText(quantity),
              decoration: InputDecoration(labelText: 'Quantité (${row.unit})'),
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              validator: positiveQuantity,
              onSaved: (value) => quantity = parseDecimal(value)!,
            ),
            TextFormField(
              decoration:
                  const InputDecoration(labelText: 'Référence (facultative)'),
              onSaved: (value) => reference = value?.trim() ?? '',
            ),
            TextFormField(
              decoration:
                  const InputDecoration(labelText: 'Note (facultative)'),
              onSaved: (value) => note = value?.trim() ?? '',
            ),
          ],
        ),
      ),
    );
    if (saved == true && context.mounted) reload();
  }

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

class _SevenDaySalesChart extends StatelessWidget {
  const _SevenDaySalesChart(
      {required this.rows, required this.currencyCode});

  final List<_DailySales> rows;
  final String currencyCode;

  @override
  Widget build(BuildContext context) {
    final maximum = rows.fold<int>(
        0, (value, row) => row.amountMinor > value ? row.amountMinor : value);
    final text = Theme.of(context).textTheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Ventes enregistrées · 7 jours', style: text.titleMedium),
            const SizedBox(height: 8),
            SizedBox(
              height: 152,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (final row in rows)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Tooltip(
                          message:
                              '${MaterialLocalizations.of(context).formatFullDate(row.day)} · ${QsmMoneyFormatter.formatMinor(row.amountMinor, currencyCode: currencyCode)}',
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              Container(
                                width: 28,
                                height: maximum == 0
                                    ? 4
                                    : (96 * row.amountMinor / maximum)
                                        .clamp(4, 96)
                                        .toDouble(),
                                decoration: BoxDecoration(
                                  color: row.amountMinor == 0
                                      ? Theme.of(context)
                                          .colorScheme
                                          .surfaceContainerHighest
                                      : Theme.of(context).colorScheme.primary,
                                  borderRadius: const BorderRadius.vertical(
                                    top: Radius.circular(6),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 7),
                              Text(
                                MaterialLocalizations.of(context)
                                    .formatCompactDate(row.day),
                                maxLines: 1,
                                overflow: TextOverflow.clip,
                                style: text.labelSmall,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RankedProductsCard extends StatelessWidget {
  const _RankedProductsCard({
    required this.title,
    required this.rows,
    this.showImages = false,
  });

  final String title;
  final List<_RankedProductRow> rows;
  final bool showImages;

  @override
  Widget build(BuildContext context) => Card(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
              child:
                  Text(title, style: Theme.of(context).textTheme.titleMedium),
            ),
            for (var index = 0; index < rows.length; index++)
              ListTile(
                leading: showImages && rows[index].imageBytes != null
                    ? ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.memory(
                          rows[index].imageBytes!,
                          width: 48,
                          height: 48,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => CircleAvatar(
                            radius: 24,
                            child: Text('${index + 1}',
                                style: Theme.of(context).textTheme.labelMedium),
                          ),
                        ),
                      )
                    : CircleAvatar(
                        radius: 24,
                        child: Text('${index + 1}',
                            style: Theme.of(context).textTheme.labelMedium),
                      ),
                title: Text(rows[index].name),
                subtitle: Text(rows[index].detail),
                trailing: Text(QsmMoneyFormatter.formatMinor(
                    rows[index].amountMinor,
                    currencyCode: rows[index].currencyCode)),
              ),
          ],
        ),
      );
}
