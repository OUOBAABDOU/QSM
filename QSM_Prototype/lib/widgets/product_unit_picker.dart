import 'package:flutter/material.dart';

import '../models/product_unit.dart';

String conversionText(ProductUnit unit, String stockUnit) {
  final factor = unit.stockFactor.toString();
  final label =
      factor.endsWith('.0') ? factor.substring(0, factor.length - 2) : factor;
  return '1 ${unit.name} = ${label.replaceFirst('.', ',')} $stockUnit';
}

class ProductUnitPicker extends StatelessWidget {
  const ProductUnitPicker({
    super.key,
    required this.label,
    required this.stockUnit,
    required this.units,
    required this.selected,
    required this.onChanged,
  });

  final String label;
  final String stockUnit;
  final List<ProductUnit> units;
  final ProductUnit? selected;
  final ValueChanged<ProductUnit?> onChanged;

  @override
  Widget build(BuildContext context) {
    final choice = selected;
    return DropdownButtonFormField<String>(
      initialValue: choice?.id ?? '',
      isExpanded: true,
      decoration: InputDecoration(
        labelText: label,
        helperText: choice == null ? null : conversionText(choice, stockUnit),
        helperMaxLines: 2,
      ),
      items: [
        DropdownMenuItem(value: '', child: Text(stockUnit)),
        for (final unit in units)
          DropdownMenuItem(
            value: unit.id,
            child: Text(unit.name, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: (id) =>
          onChanged(units.where((unit) => unit.id == id).firstOrNull),
    );
  }
}
