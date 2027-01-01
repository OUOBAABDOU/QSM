import 'dart:typed_data';

import '../../data/contacts_repository.dart';
import '../../data/currency_settings.dart';
import '../../data/security_repository.dart';
import '../../data/stock_repository.dart';
import '../models/report_models.dart';
import 'reporting_data_source.dart';

class SqliteReportingSource implements QsmReportingDataSource {
  SqliteReportingSource(this.session);
  final QsmSession session;
  static const quantityScale = 1000;

  Future<String> currencyCode() =>
      configuredCurrencyCode(session.repository.db);

  List<Object?> _filter(DateRange period, String? location) => [
        period.from.toIso8601String().substring(0, 10),
        period.toExclusive.toIso8601String().substring(0, 10),
        location,
        location,
      ];

  static const _salesFilter = '''
    substr(COALESCE(d.validated_at, d.document_date),1,10) >= ?
    AND substr(COALESCE(d.validated_at, d.document_date),1,10) < ?
    AND (? IS NULL OR d.location_id = ?)
    AND d.document_type = 'SALE' AND d.status = 'VALIDATED'
  ''';
  static const _returnsFilter = '''
    substr(r.created_at,1,10) >= ? AND substr(r.created_at,1,10) < ?
    AND (? IS NULL OR d.location_id = ?)
  ''';

  Future<bool> _finance() async {
    await session.check('reports.read');
    if (!session.can('reports.financial.read')) return false;
    await session.check('reports.financial.read');
    return true;
  }

  @override
  Future<SalesSummary?> loadSales(
      {required DateRange period, String? locationId}) async {
    if (!await _finance()) return null;
    final db = session.repository.db;
    final currency = await currencyCode();
    final rows = await db.rawQuery('''
      SELECT COUNT(*) AS count, COALESCE(SUM(CAST(ROUND(d.subtotal*100) AS INTEGER)),0) AS gross,
        COALESCE(SUM(CAST(ROUND(d.discount_total*100) AS INTEGER)),0) AS discount,
        COALESCE(SUM(CAST(ROUND((d.grand_total-d.consignment_total)*100) AS INTEGER)),0) AS total
      FROM sales_documents d WHERE $_salesFilter
    ''', _filter(period, locationId));
    final returns = await db.rawQuery('''
      SELECT COALESCE(SUM(r.credit_minor),0) AS total FROM sale_returns r
      JOIN sales_document_lines sl ON sl.id = r.sale_line_id JOIN sales_documents d ON d.id = sl.document_id
      WHERE $_returnsFilter
    ''', _filter(period, locationId));
    final sale = rows.single, refund = returns.single['total'] as int;
    return SalesSummary(
        transactionCount: sale['count'] as int,
        grossAmountMinor: sale['gross'] as int,
        discountAmountMinor: sale['discount'] as int,
        refundAmountMinor: refund,
        netAmountMinor: (sale['total'] as int) - refund,
        currencyCode: currency);
  }

  @override
  Future<List<ProductSalesRow>?> loadBestSellers(
      {required DateRange period, String? locationId, int limit = 10}) async {
    if (!await _finance()) return null;
    final filter = _filter(period, locationId);
    final currency = await currencyCode();
    final rows = await session.repository.db.rawQuery('''
      SELECT p.id, p.name, p.image_data, SUM(x.quantity) AS quantity, SUM(x.total) AS total FROM (
        SELECT sl.product_id, sl.quantity, CAST(ROUND(sl.line_total*100) AS INTEGER) AS total
        FROM sales_document_lines sl JOIN sales_documents d ON d.id = sl.document_id WHERE $_salesFilter
        UNION ALL
        SELECT sl.product_id, -r.quantity, -r.credit_minor
        FROM sale_returns r JOIN sales_document_lines sl ON sl.id = r.sale_line_id
        JOIN sales_documents d ON d.id = sl.document_id WHERE $_returnsFilter
      ) x JOIN products p ON p.id = x.product_id
      GROUP BY p.id ORDER BY quantity DESC, p.name LIMIT ?
    ''', [...filter, ...filter, limit]);
    return rows
        .map((r) => ProductSalesRow(
            productId: r['id'] as String,
            productName: r['name'] as String,
            quantityMinor: ((r['quantity'] as num) * quantityScale).round(),
            salesAmountMinor: r['total'] as int,
            currencyCode: currency,
            imageBytes: r['image_data'] as Uint8List?))
        .toList();
  }

  @override
  Future<List<StockAlertRow>?> loadStockAlerts({String? locationId}) async {
    await session.check('reports.read');
    final levels = await StockRepository().balances();
    return [
      for (final r in levels)
        if ((locationId == null || r['location_id'] == locationId) &&
            ((r['available_quantity'] as num) <= (r['min_stock'] as num) ||
                (r['max_stock'] != null &&
                    (r['available_quantity'] as num) >
                        (r['max_stock'] as num))))
          StockAlertRow(
              productId: r['product_id'] as String,
              locationId: r['location_id'] as String,
              productName: r['name'] as String,
              locationName: r['location_name'] as String,
              unit: r['unit'] as String,
              availableQuantityMinor:
                  ((r['available_quantity'] as num) * quantityScale).round(),
              minimumQuantityMinor:
                  ((r['min_stock'] as num) * quantityScale).round(),
              maximumQuantityMinor: r['max_stock'] == null
                  ? null
                  : ((r['max_stock'] as num) * quantityScale).round()),
    ];
  }

  @override
  Future<int?> loadCustomerReceivables(
          {required String currencyCode, String? locationId}) async =>
      !await _finance() || locationId != null
          ? null
          : ContactsRepository.outstanding(session.repository.db, 'CUSTOMER');

  @override
  Future<int?> loadSupplierPayables(
          {required String currencyCode, String? locationId}) async =>
      !await _finance() || locationId != null
          ? null
          : ContactsRepository.outstanding(session.repository.db, 'SUPPLIER');

  Future<int?> expenses(DateRange period, String? location) async {
    if (!await _finance()) return null;
    final rows = await session.repository.db.rawQuery('''
      SELECT COALESCE(SUM(e.amount_minor),0) AS total FROM cash_expenses e
      JOIN cash_transactions m ON m.id = e.paid_transaction_id
      JOIN cash_registers r ON r.id = m.cash_register_id
      WHERE e.status = 'PAID' AND substr(e.paid_at,1,10) >= ? AND substr(e.paid_at,1,10) < ?
        AND (? IS NULL OR r.location_id = ?)
    ''', _filter(period, location));
    return rows.single['total'] as int;
  }

  Future<List<Map<String, Object?>>> movements(
      DateRange period, String? location) async {
    await session.check('reports.read');
    final filter = _filter(period, location);
    return session.repository.db.rawQuery('''
      SELECT m.movement_type, p.unit, COUNT(*) AS entries, SUM(m.quantity) AS quantity
      FROM stock_movements m JOIN products p ON p.id = m.product_id
      WHERE substr(m.created_at,1,10) >= ? AND substr(m.created_at,1,10) < ?
        AND (? IS NULL OR ? IN (m.from_location_id,m.to_location_id))
      GROUP BY m.movement_type,p.unit ORDER BY m.movement_type,p.unit
    ''', filter);
  }
}
