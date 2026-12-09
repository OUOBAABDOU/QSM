class SupplierInvoiceLineInput {
  const SupplierInvoiceLineInput({
    this.productId,
    required this.description,
    required this.quantity,
    required this.unitPrice,
    this.taxRate = 0,
  });

  final String? productId;
  final String description;
  final double quantity;
  final double unitPrice;
  final double taxRate;
}
