class PurchaseLineInput {
  final String productId;
  final double quantity;
  final double unitCost;
  final String? conversionId;
  final double taxRate;
  final String? note;

  const PurchaseLineInput({
    required this.productId,
    required this.quantity,
    required this.unitCost,
    this.conversionId,
    this.taxRate = 0,
    this.note,
  });
}
