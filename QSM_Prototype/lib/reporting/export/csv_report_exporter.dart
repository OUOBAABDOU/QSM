import 'dart:convert';
import '../models/report_models.dart';

class CsvReportExporter {
  static String salesCsv(List<ProductSalesRow> rows) {
    final buffer = StringBuffer();
    buffer.writeln(
        'product_id;product_name;quantity_minor;sales_amount_minor;currency');
    for (final row in rows) {
      buffer.writeln([
        _cell(row.productId),
        _cell(row.productName),
        row.quantityMinor,
        row.salesAmountMinor,
        _cell(row.currencyCode),
      ].join(';'));
    }
    // BOM UTF-8 : améliore l'ouverture des accents dans certains tableurs.
    return '\uFEFF${buffer.toString()}';
  }

  static List<int> utf8Bytes(String csv) => utf8.encode(csv);

  static String _cell(String value) {
    final safe = RegExp(r'^\s*[=+@-]').hasMatch(value) ? "'$value" : value;
    final escaped = safe.replaceAll('"', '""');
    if (escaped.contains(';') ||
        escaped.contains('"') ||
        escaped.contains('\n') ||
        escaped.contains('\r')) {
      return '"$escaped"';
    }
    return escaped;
  }
}
