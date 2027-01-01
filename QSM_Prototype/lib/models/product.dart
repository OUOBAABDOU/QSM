import 'dart:typed_data';

import 'sale_tariff.dart';

const productUnits = [
  'pièce',
  'sac',
  'kg',
  'g',
  'tonne',
  'm',
  'm²',
  'm³',
  'litre',
  'bouteille',
  'canette',
  'casier',
  'carton',
  'verre',
  'rouleau',
  'boîte',
  'paquet',
];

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
    this.wholesalePrice,
    this.professionalPrice,
    required this.minStock,
    this.description,
    this.consignmentMinor = 0,
    this.imageBytes,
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
  final double? wholesalePrice;
  final double? professionalPrice;
  final double minStock;
  final String? description;
  final int consignmentMinor;
  final Uint8List? imageBytes;
  final bool active;

  double? priceFor(SaleTariff tariff) => switch (tariff) {
        SaleTariff.retail => salePrice,
        SaleTariff.wholesale => wholesalePrice,
        SaleTariff.professional => professionalPrice,
      };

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
        wholesalePrice: (map['wholesale_price'] as num?)?.toDouble(),
        professionalPrice: (map['professional_price'] as num?)?.toDouble(),
        minStock: (map['min_stock'] as num).toDouble(),
        description: map['description'] as String?,
        consignmentMinor: (map['consignment_minor'] as num?)?.toInt() ?? 0,
        imageBytes: map['image_data'] as Uint8List?,
        active: (map['active'] as int) == 1,
      );
}
