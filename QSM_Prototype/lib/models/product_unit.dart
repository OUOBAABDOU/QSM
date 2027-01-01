class ProductUnit {
  const ProductUnit({
    required this.id,
    required this.productId,
    required this.name,
    required this.stockFactor,
    this.consignmentMinor = 0,
  });

  factory ProductUnit.fromRow(Map<String, Object?> row) => ProductUnit(
        id: row['id'] as String,
        productId: row['product_id'] as String,
        name: row['name'] as String,
        stockFactor: (row['stock_factor'] as num).toDouble(),
        consignmentMinor: (row['consignment_minor'] as num?)?.toInt() ?? 0,
      );

  final String id;
  final String productId;
  final String name;
  final double stockFactor;
  final int consignmentMinor;
}

class OrderLineUnit {
  OrderLineUnit.fromRow(Map<String, Object?> row)
      : name = (row['entered_unit'] ?? row['unit']) as String,
        stockFactor = (row['stock_factor'] as num?)?.toDouble() ?? 1,
        enteredQuantity = (row['entered_quantity'] as num?)?.toDouble(),
        enteredUnitPrice = (row['entered_unit_price'] as num?)?.toDouble();

  final String name;
  final double stockFactor;
  final double? enteredQuantity;
  final double? enteredUnitPrice;

  double displayQuantity(num stockQuantity) => stockQuantity / stockFactor;
}
