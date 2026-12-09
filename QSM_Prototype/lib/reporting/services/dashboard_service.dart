import '../models/report_models.dart';
import '../repositories/reporting_data_source.dart';

class DashboardService {
  DashboardService(this.source);
  final QsmReportingDataSource source;

  Future<DashboardReport> loadDashboard({
    required DateRange period,
    required String currencyCode,
    String? locationId,
  }) async {
    final duration = period.toExclusive.difference(period.from);
    final previous = DateRange(
      from: period.from.subtract(duration),
      toExclusive: period.from,
    );

    final results = await Future.wait<Object?>([
      source.loadSales(period: period, locationId: locationId),
      source.loadSales(period: previous, locationId: locationId),
      source.loadBestSellers(period: period, locationId: locationId),
      source.loadStockAlerts(locationId: locationId),
      source.loadCustomerReceivables(
          currencyCode: currencyCode, locationId: locationId),
      source.loadSupplierPayables(
          currencyCode: currencyCode, locationId: locationId),
    ]);

    final unavailable = <String>[];
    if (results[0] == null) unavailable.add('Ventes');
    if (results[1] == null) unavailable.add('Comparaison période précédente');
    if (results[2] == null) unavailable.add('Produits les plus vendus');
    if (results[3] == null) unavailable.add('Alertes de stock');
    if (results[4] == null) unavailable.add('Créances clients');
    if (results[5] == null) unavailable.add('Dettes fournisseurs');

    return DashboardReport(
      period: period,
      sales: results[0] as SalesSummary?,
      previousSales: results[1] as SalesSummary?,
      bestSellers: results[2] as List<ProductSalesRow>?,
      stockAlerts: results[3] as List<StockAlertRow>?,
      customerReceivablesMinor: results[4] as int?,
      supplierPayablesMinor: results[5] as int?,
      currencyCode: currencyCode,
      unavailableSections: unavailable,
    );
  }

  /// Variation en points de pourcentage (ex. 12 = +12 %).
  /// null signifie que la comparaison n'est pas calculable.
  static double? salesVariationPercent(
      SalesSummary current, SalesSummary previous) {
    if (previous.netAmountMinor == 0) return null;
    return ((current.netAmountMinor - previous.netAmountMinor) * 100.0) /
        previous.netAmountMinor;
  }
}
