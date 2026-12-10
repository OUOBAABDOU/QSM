class SaleLineInput {
  final String productId;
  final double quantity;
  final double unitPrice;
  final String? conversionId;
  final double discountRate;
  final double taxRate;

  const SaleLineInput({
    required this.productId,
    required this.quantity,
    required this.unitPrice,
    this.conversionId,
    this.discountRate = 0,
    this.taxRate = 0,
  });
}
