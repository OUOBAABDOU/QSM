class SiteMaterialInput {
  final String productId;
  final String stockLocationId;
  final double quantity;
  final double unitCost;
  final String? lotNumber;
  final String? serialNumber;
  final String? note;

  const SiteMaterialInput({
    required this.productId,
    required this.stockLocationId,
    required this.quantity,
    this.unitCost = 0,
    this.lotNumber,
    this.serialNumber,
    this.note,
  });
}
