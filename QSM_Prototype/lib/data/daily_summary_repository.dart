import 'cash_repository.dart';
import 'currency_settings.dart';
import 'security_repository.dart';
import 'stock_repository.dart';
import 'stock_traceability.dart';
import 'supplier_billing_repository.dart';

class DailySummary {
  const DailySummary({
    required this.date,
    required this.currency,
    this.salesMinor,
    this.saleCount,
    this.receivedMinor,
    this.refundMinor,
    this.expensesMinor,
    this.cashBalanceMinor,
    this.stockAlertCount,
    this.expiryAlertCount,
    this.estimatedMarginMinor,
    this.missingCostLines,
    this.personalExpensesMinor,
    this.stockValueMinor,
    this.overdueCustomerCreditMinor,
    this.overdueSupplierInvoiceMinor,
  });

  final DateTime date;
  final String currency;
  final int? salesMinor, saleCount, receivedMinor, refundMinor, expensesMinor;
  final int? cashBalanceMinor, stockAlertCount, expiryAlertCount;
  final int? estimatedMarginMinor, missingCostLines;
  final int? personalExpensesMinor;
  final int? stockValueMinor;
  final int? overdueCustomerCreditMinor, overdueSupplierInvoiceMinor;
}

class DailySummaryRepository {
  DailySummaryRepository(this.session);
  final QsmSession session;

  Future<DailySummary> load({DateTime? day}) async {
    await session.repository.requireActive(session);
    final date = _localDate(day ?? DateTime.now());
    final db = session.repository.db;
    final currency = await configuredCurrencyCode(db);
    int? sales, count, received, refunds, expenses, cashBalance, stockAlerts;
    int? expiryAlerts;
    int? margin, missingCosts;
    int? personalExpenses;
    int? stockValue;
    int? overdueCustomerCredit, overdueSupplierInvoice;
    if (session.can('sales.read')) {
      await session.check('sales.read');
      final row = (await db.rawQuery('''
        SELECT COUNT(*) AS count, COALESCE(SUM(CAST(ROUND((grand_total - consignment_total) * 100) AS INTEGER)), 0) AS total
        FROM sales_documents WHERE document_type = 'SALE' AND status = 'VALIDATED'
          AND substr(COALESCE(validated_at, document_date), 1, 10) = ?
      ''', [date])).single;
      count = row['count'] as int;
      sales = row['total'] as int;
    }
    if (session.can('reports.financial.read')) {
      await session.check('reports.financial.read');
      final saleMargin = (await db.rawQuery('''
        SELECT COUNT(*) - COUNT(l.unit_cost_at_sale) AS missing,
          COALESCE(SUM(l.line_subtotal - l.line_discount - l.quantity * l.unit_cost_at_sale), 0) AS margin
        FROM sales_document_lines l JOIN sales_documents d ON d.id = l.document_id
        WHERE d.document_type = 'SALE' AND d.status = 'VALIDATED'
          AND substr(COALESCE(d.validated_at, d.document_date), 1, 10) = ?
      ''', [date])).single;
      final returnMargin = (await db.rawQuery('''
        SELECT COUNT(*) - COUNT(l.unit_cost_at_sale) AS missing,
          COALESCE(SUM(r.quantity *
            ((l.line_subtotal - l.line_discount) / l.quantity - l.unit_cost_at_sale)), 0) AS margin
        FROM sale_returns r JOIN sales_document_lines l ON l.id = r.sale_line_id
        WHERE date(r.created_at, 'localtime') = ?
      ''', [date])).single;
      missingCosts =
          (saleMargin['missing'] as int) + (returnMargin['missing'] as int);
      if (missingCosts == 0) {
        // Customer returns reverse the margin earned on those returned units.
        final netMargin =
            (saleMargin['margin'] as num) - (returnMargin['margin'] as num);
        margin = (netMargin * 100).round();
      }
      if (date == _localDate(DateTime.now())) {
        final receivables = await CashRepository(db).receivableSales();
        overdueCustomerCredit = receivables.fold<int>(0, (total, row) {
          final due = row['due_on'] as String?;
          final remaining = row['remaining_minor'] as int;
          return due != null && due.compareTo(date) <= 0 && remaining > 0
              ? total + remaining
              : total;
        });
        final invoices = await SupplierBillingRepository(db).invoices();
        overdueSupplierInvoice = invoices.fold<int>(0, (total, row) {
          final due = row['due_date'] as String?;
          final remaining = row['remaining_minor'] as int;
          return row['status'] != 'CANCELLED' &&
                  due != null && due.compareTo(date) <= 0 && remaining > 0
              ? total + remaining
              : total;
        });
      }
    }
    if (session.can('cash.manage')) {
      await session.check('cash.manage');
      final row = (await db.rawQuery('''
        SELECT COALESCE(SUM(CASE WHEN transaction_type = 'payment' THEN amount_minor ELSE 0 END), 0) AS received,
          COALESCE(SUM(CASE WHEN transaction_type = 'refund' THEN amount_minor ELSE 0 END), 0) AS refunds
        FROM cash_transactions WHERE date(created_at, 'localtime') = ?
      ''', [date])).single;
      received = row['received'] as int;
      refunds = row['refunds'] as int;
      final expenseRows = (await db.rawQuery('''
        SELECT COALESCE(SUM(CASE WHEN expense_kind = 'business' THEN amount_minor ELSE 0 END), 0) AS business,
          COALESCE(SUM(CASE WHEN expense_kind = 'personal' THEN amount_minor ELSE 0 END), 0) AS personal
        FROM cash_expenses
        WHERE status = 'PAID' AND date(paid_at, 'localtime') = ?
      ''', [date])).single;
      expenses = expenseRows['business'] as int;
      if (session.can('settings.manage')) {
        await session.check('settings.manage');
        personalExpenses = expenseRows['personal'] as int;
      }
      if (date == _localDate(DateTime.now())) {
        final open = await db.query('cash_sessions',
            columns: ['id'], where: "status = 'open'");
        if (open.isNotEmpty) {
          cashBalance = 0;
          final cash = CashRepository(db);
          for (final row in open) {
            cashBalance = cashBalance! +
                await cash.expectedCashBalance(row['id'] as String);
          }
        }
      }
    }
    if (session.can('stock.read') && date == _localDate(DateTime.now())) {
      await session.check('stock.read');
      final balances = await StockRepository().balances();
      stockAlerts = balances
          .where((row) =>
              (row['available_quantity'] as num) <= (row['min_stock'] as num))
          .length;
      expiryAlerts = (await StockTraceability(session).expiries()).length;
      if (session.can('reports.financial.read')) {
        await session.check('reports.financial.read');
        final costs = await db.query('products',
            columns: ['id', 'purchase_price'], where: 'active = 1');
        final purchasePrice = {
          for (final row in costs)
            row['id'] as String: (row['purchase_price'] as num).toDouble(),
        };
        stockValue = 0;
        for (final balance in balances) {
          final cost = purchasePrice[balance['product_id'] as String];
          if (cost == null) continue;
          stockValue = stockValue! +
              ((balance['quantity'] as num).toDouble() * cost * 100).round();
        }
      }
    }
    return DailySummary(
        date: day ?? DateTime.now(),
        currency: currency,
        salesMinor: sales,
        saleCount: count,
        receivedMinor: received,
        refundMinor: refunds,
        expensesMinor: expenses,
        cashBalanceMinor: cashBalance,
        stockAlertCount: stockAlerts,
        expiryAlertCount: expiryAlerts,
        estimatedMarginMinor: margin,
        missingCostLines: missingCosts,
        personalExpensesMinor: personalExpenses,
        stockValueMinor: stockValue,
        overdueCustomerCreditMinor: overdueCustomerCredit,
        overdueSupplierInvoiceMinor: overdueSupplierInvoice);
  }
}

String _localDate(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
