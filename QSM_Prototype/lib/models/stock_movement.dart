class StockMovement {
  const StockMovement(
      {required this.id,
      required this.productName,
      required this.sku,
      required this.type,
      required this.quantity,
      this.fromLocation,
      this.toLocation,
      this.reference,
      this.note,
      required this.createdAt});
  final String id, productName, sku, type, createdAt;
  final double quantity;
  final String? fromLocation, toLocation, reference, note;

  factory StockMovement.fromMap(Map<String, Object?> m) => StockMovement(
        id: m['id']! as String,
        productName: m['product_name']! as String,
        sku: m['sku']! as String,
        type: m['movement_type']! as String,
        quantity: (m['quantity'] as num).toDouble(),
        fromLocation: m['from_name'] as String?,
        toLocation: m['to_name'] as String?,
        reference: m['reference'] as String?,
        note: m['note'] as String?,
        createdAt: m['created_at']! as String,
      );
}
