import 'dart:typed_data';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'session_scope.dart';
import '../data/app_database.dart';
import '../data/currency_settings.dart';
import '../data/product_repository.dart';
import '../data/activity_configuration_repository.dart';
import '../models/product.dart';
import '../screens/product_units_screen.dart';
import 'barcode_scan_button.dart';
import 'save_dialog.dart';

class ProductForm extends StatefulWidget {
  const ProductForm(
      {super.key,
      required this.repository,
      required this.categories,
      this.simplified = false,
      this.product});
  final ProductRepository repository;
  final List<Map<String, Object?>> categories;
  final Product? product;
  final bool simplified;
  @override
  State<ProductForm> createState() => _ProductFormState();
}

class _ProductFormState extends State<ProductForm> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _barcode,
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
  Uint8List? _imageBytes;
  bool _removeImage = false;
  String _currencyCode = 'XOF';
  List<ProductField> _customFields = const [];
  List<String> _configuredUnits = productUnits;
  final Map<String, TextEditingController> _customControllers = {};

  @override
  void initState() {
    super.initState();
    final p = widget.product;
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
    _imageBytes = p?.imageBytes;
    _loadCurrency();
    _loadCustomSettings();
  }

  Future<void> _loadCurrency() async {
    try {
      final code = await configuredCurrencyCode(AppDatabase.instance.db);
      if (mounted) setState(() => _currencyCode = code);
    } catch (_) {
      // Keep the standard currency if local settings are unavailable.
    }
  }

  Future<void> _loadCustomSettings() async {
    try {
      final fields = await widget.repository.customFields();
      final units = await widget.repository.configuredUnits();
      final values = widget.product == null
          ? const <String, String>{}
          : await widget.repository.customFieldValues(widget.product!.id);
      if (!mounted) return;
      for (final field in fields) {
        _customControllers[field.id] =
            TextEditingController(text: values[field.id] ?? '');
      }
      setState(() {
        _customFields = fields;
        _configuredUnits = units;
        if (!_configuredUnits.contains(_unit)) {
          _configuredUnits = [..._configuredUnits, _unit];
        }
      });
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(
                'Les options personnalisées ne sont pas disponibles : $error')));
      }
    }
  }

  @override
  void dispose() {
    for (final c in [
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
    for (final controller in _customControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  String? _required(String? value) =>
      value == null || value.trim().isEmpty ? 'Champ obligatoire' : null;
  double _number(TextEditingController c) =>
      double.tryParse(c.text.replaceAll(',', '.')) ?? 0;

  Future<void> _chooseImage() async {
    try {
      final files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['jpg', 'jpeg', 'png'],
      );
      if (files.isEmpty) return;
      final bytes = await files.single.readAsBytes();
      final isPng = bytes.length >= 8 &&
          bytes[0] == 0x89 &&
          bytes[1] == 0x50 &&
          bytes[2] == 0x4e &&
          bytes[3] == 0x47;
      final isJpeg = bytes.length >= 3 &&
          bytes[0] == 0xff &&
          bytes[1] == 0xd8 &&
          bytes[2] == 0xff;
      if (!isPng && !isJpeg) {
        throw const FormatException('Choisis une photo PNG ou JPEG.');
      }
      _setImage(bytes);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Photo non ajoutée : $error')));
      }
    }
  }

  Future<void> _captureImage() async {
    try {
      final image = await ImagePicker().pickImage(
        source: ImageSource.camera,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 82,
      );
      if (image == null) return;
      _setImage(await image.readAsBytes());
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Photo non capturée : $error')));
      }
    }
  }

  void _setImage(Uint8List bytes) {
    if (bytes.length > 2 * 1024 * 1024) {
      throw const FormatException('La photo doit faire 2 Mo maximum.');
    }
    if (!mounted) return;
    setState(() {
      _imageBytes = bytes;
      _removeImage = false;
    });
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      await SessionScope.of(context)?.check('products.manage');
      await widget.repository.save(
          id: widget.product?.id,
          sku: widget.product?.sku ?? '',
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
          description: _description.text,
          imageBytes: _imageBytes,
          removeImage: _removeImage,
          customFields: {
            for (final field in _customFields)
              field.id: _customControllers[field.id]?.text ?? '',
          });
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
                Card.outlined(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Codes produit automatiques'),
                        const SizedBox(height: 4),
                        if (widget.product == null)
                          const Text(
                              'La référence sera créée automatiquement. Le code-barres peut être saisi ou scanné; s’il est vide, QSM en attribue un.')
                        else ...[
                          SelectableText('Référence : ${widget.product!.sku}'),
                          const Text(
                              'La référence est gérée automatiquement. Le code-barres peut être modifié ci-dessous.'),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                    controller: _name,
                    decoration:
                        const InputDecoration(labelText: 'Désignation *'),
                    validator: _required),
                const SizedBox(height: 12),
                Card.outlined(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Photo du produit',
                            style: Theme.of(context).textTheme.titleSmall),
                        const SizedBox(height: 8),
                        if (_imageBytes != null)
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: Image.memory(
                              _imageBytes!,
                              width: double.infinity,
                              height: 140,
                              fit: BoxFit.contain,
                              errorBuilder: (_, __, ___) => const SizedBox(
                                height: 64,
                                child: Center(
                                    child: Text('Aperçu de la photo impossible')),
                              ),
                            ),
                          )
                        else
                          const SizedBox(
                            height: 64,
                            child: Center(
                              child: Icon(Icons.local_drink_outlined, size: 34),
                            ),
                          ),
                        const SizedBox(height: 8),
                        Wrap(spacing: 8, children: [
                          if (Platform.isAndroid)
                            OutlinedButton.icon(
                              onPressed: _saving ? null : _captureImage,
                              icon: const Icon(Icons.photo_camera_outlined),
                              label: const Text('Prendre une photo'),
                            ),
                          OutlinedButton.icon(
                            onPressed: _saving ? null : _chooseImage,
                            icon: const Icon(Icons.add_photo_alternate_outlined),
                            label: Text(_imageBytes == null
                                ? 'Ajouter une photo'
                                : 'Changer la photo'),
                          ),
                          if (_imageBytes != null)
                            TextButton.icon(
                              onPressed: _saving
                                  ? null
                                  : () => setState(() {
                                        _imageBytes = null;
                                        _removeImage = true;
                                      }),
                              icon: const Icon(Icons.delete_outline),
                              label: const Text('Retirer'),
                            ),
                        ]),
                        const Text('PNG ou JPEG · 2 Mo maximum'),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                    controller: _barcode,
                    decoration: InputDecoration(
                      labelText: 'Code-barres (facultatif)',
                      helperText:
                          'Saisir ou scanner le code existant. Vide à la création : QSM en génère un.',
                      suffixIcon: BarcodeScanButton.isSupported
                          ? BarcodeScanButton(
                              onScanned: _saving
                                  ? null
                                  : (code) => setState(() {
                                        _barcode.text = code;
                                      }),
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
                      if (_categoryId != null &&
                          !widget.categories.any((c) => c['id'] == _categoryId))
                        DropdownMenuItem<String?>(
                            value: _categoryId,
                            child: Text(widget.product?.categoryName ??
                                'Catégorie archivée')),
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
                    items: {..._configuredUnits, _unit}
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
                          decoration: InputDecoration(
                              labelText: 'Prix d’achat',
                              suffixText: _currencyCode),
                          validator: _validNumber)),
                  const SizedBox(width: 12),
                  Expanded(
                      child: TextFormField(
                          controller: _sale,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration: InputDecoration(
                              labelText: 'Prix de vente',
                              suffixText: _currencyCode,
                              helperText: 'Tarif détail'),
                          validator: _validNumber))
                ]),
                if (!widget.simplified) ...[
                  const SizedBox(height: 12),
                  _optionalPrice('Prix de gros', _wholesale),
                  const SizedBox(height: 12),
                  _optionalPrice('Prix professionnel', _professional),
                ],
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
                for (final field in _customFields) ...[
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _customControllers[field.id],
                    keyboardType: field.kind == 'number'
                        ? const TextInputType.numberWithOptions(decimal: true)
                        : TextInputType.text,
                    decoration: InputDecoration(
                      labelText: field.name,
                      suffixText: field.kind == 'number' ? 'Nombre' : null,
                    ),
                  ),
                ],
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
        decoration: InputDecoration(
            labelText: label,
            suffixText: _currencyCode,
            hintText: 'Facultatif'),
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
