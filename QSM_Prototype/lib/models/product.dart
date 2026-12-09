class Product {
  const Product({
    required this.id,
    required this.sku,
    this.barcode,
    required this.name,
    this.categoryId,
    this.categoryName,
    required this.unit,
    required this.purchasePrice,
    required this.salePrice,
    required this.minStock,
    this.description,
    required this.active,
  });

  final String id;
  final String sku;
  final String? barcode;
  final String name;
  final String? categoryId;
  final String? categoryName;
  final String unit;
  final double purchasePrice;
  final double salePrice;
  final double minStock;
  final String? description;
  final bool active;

  factory Product.fromMap(Map<String, Object?> map) => Product(
    id: map['id']! as String,
    sku: map['sku']! as String,
    barcode: map['barcode'] as String?,
    name: map['name']! as String,
    categoryId: map['category_id'] as String?,
    categoryName: map['category_name'] as String?,
    unit: map['unit']! as String,
    purchasePrice: (map['purchase_price'] as num).toDouble(),
    salePrice: (map['sale_price'] as num).toDouble(),
    minStock: (map['min_stock'] as num).toDouble(),
    description: map['description'] as String?,
    active: (map['active'] as int) == 1,
  );
}
