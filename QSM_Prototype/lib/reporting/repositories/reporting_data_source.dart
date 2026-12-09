import '../models/report_models.dart';

/// Contrat d'accès en lecture. À implémenter avec le schéma consolidé de QSM.
/// Les méthodes peuvent retourner null si le domaine n'est pas encore disponible.
abstract class QsmReportingDataSource {
  Future<SalesSummary?> loadSales({
    required DateRange period,
    String? locationId,
  });

  Future<List<ProductSalesRow>?> loadBestSellers({
    required DateRange period,
    String? locationId,
    int limit = 10,
  });

  Future<List<StockAlertRow>?> loadStockAlerts({
    String? locationId,
  });

  /// Montants en unités monétaires mineures, positifs.
  Future<int?> loadCustomerReceivables({
    required String currencyCode,
    String? locationId,
  });

  Future<int?> loadSupplierPayables({
    required String currencyCode,
    String? locationId,
  });
}
