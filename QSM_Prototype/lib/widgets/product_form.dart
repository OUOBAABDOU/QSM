import 'package:flutter/material.dart';
import 'session_scope.dart';
import '../data/product_repository.dart';
import '../models/product.dart';
import '../screens/product_units_screen.dart';
import 'barcode_scan_button.dart';
import 'save_dialog.dart';

class ProductForm extends StatefulWidget {
  const ProductForm(
      {super.key,
      required this.repository,
      required this.categories,
      this.product});
  final ProductRepository repository;
  final List<Map<String, Object?>> categories;
  final Product? product;
  @override
  State<ProductForm> createState() => _ProductFormState();
}

class _ProductFormState extends State<ProductForm> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _sku,
      _barcode,
      _name,
      _purchase,
      _sale,
      _wholesale,
      _professional,
      _minStock,
      _description;
  String? _categoryId;
  String _unit = 'pièce';
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final p = widget.product;
    _sku = TextEditingController(text: p?.sku ?? '');
    _barcode = TextEditingController(text: p?.barcode ?? '');
    _name = TextEditingController(text: p?.name ?? '');
    _purchase = TextEditingController(text: p?.purchasePrice.toString() ?? '0');
    _sale = TextEditingController(text: p?.salePrice.toString() ?? '0');
    _wholesale =
        TextEditingController(text: p?.wholesalePrice?.toString() ?? '');
    _professional =
        TextEditingController(text: p?.professionalPrice?.toString() ?? '');
    _minStock = TextEditingController(text: p?.minStock.toString() ?? '0');
    _description = TextEditingController(text: p?.description ?? '');
    _categoryId = p?.categoryId;
    _unit = p?.unit ?? 'pièce';
  }

  @override
  void dispose() {
    for (final c in [
      _sku,
      _barcode,
      _name,
      _purchase,
      _sale,
      _wholesale,
      _professional,
      _minStock,
      _description
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  String? _required(String? value) =>
      value == null || value.trim().isEmpty ? 'Champ obligatoire' : null;
  double _number(TextEditingController c) =>
      double.tryParse(c.text.replaceAll(',', '.')) ?? 0;

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      await SessionScope.of(context)?.check('products.manage');
      await widget.repository.save(
          id: widget.product?.id,
          sku: _sku.text,
          barcode: _barcode.text,
          name: _name.text,
          categoryId: _categoryId,
          unit: _unit,
          purchasePrice: _number(_purchase),
          salePrice: _number(_sale),
          saleTariffs: (
            wholesale: parseDecimal(_wholesale.text),
            professional: parseDecimal(_professional.text),
          ),
          minStock: _number(_minStock),
          description: _description.text);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Enregistrement impossible : $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(
            widget.product == null ? 'Nouveau produit' : 'Modifier le produit'),
        content: SizedBox(
          width: 560,
          child: Form(
              key: _formKey,
              child: SingleChildScrollView(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                TextFormField(
                    controller: _sku,
                    decoration:
                        const InputDecoration(labelText: 'Référence / SKU *'),
                    validator: _required),
                const SizedBox(height: 12),
                TextFormField(
                    controller: _name,
                    decoration:
                        const InputDecoration(labelText: 'Désignation *'),
                    validator: _required),
                const SizedBox(height: 12),
                TextFormField(
                    controller: _barcode,
                    decoration: InputDecoration(
                      labelText: 'Code-barres (facultatif)',
                      suffixIcon: BarcodeScanButton.isSupported
                          ? BarcodeScanButton(
                              onScanned: _saving
                                  ? null
                                  : (code) => _barcode.text = code,
                            )
                          : null,
                    )),
                const SizedBox(height: 12),
                DropdownButtonFormField<String?>(
                    initialValue: _categoryId,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Catégorie'),
                    items: [
                      const DropdownMenuItem<String?>(
                          value: null, child: Text('Sans catégorie')),
                      ...widget.categories.map((c) => DropdownMenuItem<String?>(
                          value: c['id']! as String,
                          child: Text(c['name']! as String,
                              overflow: TextOverflow.ellipsis)))
                    ],
                    onChanged: (v) => setState(() => _categoryId = v)),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                    initialValue: _unit,
                    isExpanded: true,
                    decoration:
                        const InputDecoration(labelText: 'Unité de mesure'),
                    items: {...productUnits, _unit}
                        .map((u) => DropdownMenuItem(value: u, child: Text(u)))
                        .toList(),
                    onChanged: (v) => setState(() => _unit = v ?? 'pièce')),
                if (widget.product case final product?)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: _saving || _unit != product.unit
                          ? null
                          : () => Navigator.of(context)
                                  .push(MaterialPageRoute<void>(
                                builder: (_) =>
                                    ProductUnitsScreen(product: product),
                              )),
                      icon: const Icon(Icons.swap_horiz),
                      label: const Text('Conversions d’unités'),
                    ),
                  ),
                const SizedBox(height: 12),
                Row(children: [
                  Expanded(
                      child: TextFormField(
                          controller: _purchase,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration:
                              const InputDecoration(labelText: 'Prix d’achat'),
                          validator: _validNumber)),
                  const SizedBox(width: 12),
                  Expanded(
                      child: TextFormField(
                          controller: _sale,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration: const InputDecoration(
                              labelText: 'Prix de vente',
                              helperText: 'Tarif détail'),
                          validator: _validNumber))
                ]),
                const SizedBox(height: 12),
                _optionalPrice('Prix de gros', _wholesale),
                const SizedBox(height: 12),
                _optionalPrice('Prix professionnel', _professional),
                const SizedBox(height: 12),
                TextFormField(
                    controller: _minStock,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                        labelText:
                            'Seuil minimum (préparation du module stock)'),
                    validator: _validNumber),
                const SizedBox(height: 12),
                TextFormField(
                    controller: _description,
                    maxLines: 2,
                    decoration: const InputDecoration(
                        labelText: 'Description / notes')),
              ]))),
        ),
        actions: [
          TextButton(
              onPressed: _saving ? null : () => Navigator.pop(context, false),
              child: const Text('Annuler')),
          FilledButton(
              onPressed: _saving ? null : _save,
              child: _saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('Enregistrer'))
        ],
      );

  Widget _optionalPrice(String label, TextEditingController controller) =>
      TextFormField(
        controller: controller,
        decoration: InputDecoration(labelText: label, hintText: 'Facultatif'),
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        validator: (value) =>
            value == null || value.trim().isEmpty ? null : _validNumber(value),
      );

  String? _validNumber(String? value) {
    if (value == null || value.trim().isEmpty) return 'Saisir un nombre';
    final n = double.tryParse(value.replaceAll(',', '.'));
    if (n == null || !n.isFinite || n < 0) return 'Nombre invalide';
    return null;
  }
}
