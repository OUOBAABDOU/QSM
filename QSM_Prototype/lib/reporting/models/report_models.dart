import 'dart:typed_data';

class DateRange {
  final DateTime from;
  final DateTime toExclusive;
  const DateRange({required this.from, required this.toExclusive});
}

class MetricValue {
  final int amountMinor;
  final String currencyCode;
  final bool available;
  const MetricValue({
    required this.amountMinor,
    required this.currencyCode,
    this.available = true,
  });
}

class SalesSummary {
  final int transactionCount;
  final int grossAmountMinor;
  final int discountAmountMinor;
  final int refundAmountMinor;
  final int netAmountMinor;
  final String currencyCode;
  const SalesSummary({
    required this.transactionCount,
    required this.grossAmountMinor,
    required this.discountAmountMinor,
    required this.refundAmountMinor,
    required this.netAmountMinor,
    required this.currencyCode,
  });
}

class ProductSalesRow {
  final String productId;
  final String productName;
  final int quantityMinor;
  final int salesAmountMinor;
  final String currencyCode;
  final Uint8List? imageBytes;
  const ProductSalesRow({
    required this.productId,
    required this.productName,
    required this.quantityMinor,
    required this.salesAmountMinor,
    required this.currencyCode,
    this.imageBytes,
  });
}

class StockAlertRow {
  final String productId;
  final String locationId;
  final String productName;
  final String locationName;
  final int availableQuantityMinor;
  final int minimumQuantityMinor;
  final int? maximumQuantityMinor;
  final String unit;
  const StockAlertRow({
    required this.productId,
    required this.locationId,
    required this.productName,
    required this.locationName,
    required this.availableQuantityMinor,
    required this.minimumQuantityMinor,
    this.maximumQuantityMinor,
    required this.unit,
  });
}

class DashboardReport {
  final DateRange period;
  final SalesSummary? sales;
  final SalesSummary? previousSales;
  final List<ProductSalesRow>? bestSellers;
  final List<StockAlertRow>? stockAlerts;
  final int? customerReceivablesMinor;
  final int? supplierPayablesMinor;
  final String? currencyCode;
  final List<String> unavailableSections;

  const DashboardReport({
    required this.period,
    this.sales,
    this.previousSales,
    this.bestSellers,
    this.stockAlerts,
    this.customerReceivablesMinor,
    this.supplierPayablesMinor,
    this.currencyCode,
    this.unavailableSections = const [],
  });
}
