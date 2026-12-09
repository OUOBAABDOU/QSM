class PurchaseLineInput {
  final String productId;
  final double quantity;
  final double unitCost;
  final double taxRate;
  final String? note;

  const PurchaseLineInput({
    required this.productId,
    required this.quantity,
    required this.unitCost,
    this.taxRate = 0,
    this.note,
  });
}
