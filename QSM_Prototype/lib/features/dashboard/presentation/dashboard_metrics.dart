import 'package:flutter/material.dart';

import '../../../core/format/qsm_money_formatter.dart';
import '../../../core/theme/qsm_colors.dart';
import '../../../reporting/models/report_models.dart';
import '../../../shared/widgets/qsm_stat_card.dart';

@immutable
class DashboardMetric {
  const DashboardMetric({
    required this.label,
    required this.amountMinor,
    required this.currencyCode,
    required this.icon,
    this.tone = QsmTone.info,
    this.detail,
  });

  final String label;
  final int amountMinor;
  final String currencyCode;
  final IconData icon;
  final QsmTone tone;
  final String? detail;

  static List<DashboardMetric> fromReport(
    DashboardReport report, {
    int? expensesMinor,
    double? salesVariationPercent,
  }) {
    final currency = report.currencyCode ?? 'XOF';
    final sales = report.sales;
    final variation = salesVariationPercent == null
        ? null
        : salesVariationPercent.toStringAsFixed(1).replaceAll('.', ',');
    return [
      if (sales != null)
        DashboardMetric(
          label: 'Ventes nettes',
          amountMinor: sales.netAmountMinor,
          currencyCode: sales.currencyCode,
          icon: Icons.point_of_sale,
          detail: [
            '${sales.transactionCount} vente(s)',
            'Retours ${QsmMoneyFormatter.formatMinor(sales.refundAmountMinor, currencyCode: sales.currencyCode)}',
            if (variation != null) 'Évolution $variation %',
          ].join(' · '),
        ),
      if (sales != null && expensesMinor != null)
        DashboardMetric(
          label: 'Dépenses réglées',
          amountMinor: expensesMinor,
          currencyCode: currency,
          icon: Icons.receipt_long_outlined,
          tone: QsmTone.neutral,
        ),
      if (report.customerReceivablesMinor case final int amount)
        DashboardMetric(
          label: 'Créances clients',
          amountMinor: amount,
          currencyCode: currency,
          icon: Icons.people_outline,
          tone: QsmTone.warning,
        ),
      if (report.supplierPayablesMinor case final int amount)
        DashboardMetric(
          label: 'Dettes fournisseurs',
          amountMinor: amount,
          currencyCode: currency,
          icon: Icons.local_shipping_outlined,
          tone: QsmTone.neutral,
        ),
    ];
  }
}

class DashboardMetricGrid extends StatelessWidget {
  const DashboardMetricGrid({super.key, required this.metrics});

  final List<DashboardMetric> metrics;

  @override
  Widget build(BuildContext context) {
    if (metrics.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(builder: (context, constraints) {
      const gap = 12.0;
      const minCardWidth = 245.0;
      final width = constraints.maxWidth;
      final columns =
          ((width + gap) / (minCardWidth + gap)).floor().clamp(1, 4);
      final cardWidth = (width - gap * (columns - 1)) / columns;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final metric in metrics)
            SizedBox(
              width: cardWidth,
              child: QsmStatCard(
                label: metric.label,
                value: QsmMoneyFormatter.formatMinor(
                  metric.amountMinor,
                  currencyCode: metric.currencyCode,
                ),
                icon: metric.icon,
                tone: metric.tone,
                detail: metric.detail,
              ),
            ),
        ],
      );
    });
  }
}
