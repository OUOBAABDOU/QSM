import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../data/purchase_repository.dart';
import '../models/product_unit.dart';
import '../models/purchase_line_input.dart';
import 'product_unit_picker.dart';
import 'save_dialog.dart';
import 'session_scope.dart';
import 'workflow_widgets.dart';

class SupplierForm extends StatelessWidget {
  const SupplierForm({super.key, required this.repository, this.supplier});

  final PurchaseRepository repository;
  final Map<String, Object?>? supplier;

  @override
  Widget build(BuildContext context) {
    final values = <String, String?>{};
    final original = supplier;
    const fields = [
      ('code', 'Code fournisseur'),
      ('name', 'Nom du fournisseur'),
      ('phone', 'Téléphone'),
      ('email', 'Adresse e-mail'),
      ('contact_person', 'Personne à contacter'),
      ('address', 'Adresse'),
      ('tax_number', 'Numéro fiscal'),
      ('notes', 'Notes'),
    ];
    return SaveDialog(
      permission: 'purchases.manage',
      title:
          original == null ? 'Nouveau fournisseur' : 'Modifier le fournisseur',
      onSave: () async {
        if (original != null) {
          await repository.updateSupplier(original['id'] as String, values);
          return;
        }
        await repository.createSupplier(
          code: values['code']!,
          name: values['name']!,
          phone: values['phone'],
          email: values['email'],
          contactPerson: values['contact_person'],
          address: values['address'],
          taxNumber: values['tax_number'],
          notes: values['notes'],
        );
      },
      content: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 12,
        children: [
          for (final (name, label) in fields)
            TextFormField(
              initialValue: original?[name] as String?,
              decoration: InputDecoration(labelText: label),
              validator: name == 'code' || name == 'name' ? requiredText : null,
              keyboardType: switch (name) {
                'phone' => TextInputType.phone,
                'email' => TextInputType.emailAddress,
                _ => TextInputType.text,
              },
              onSaved: (value) {
                final clean = value?.trim();
                values[name] = clean == null || clean.isEmpty ? null : clean;
              },
            ),
        ],
      ),
    );
  }
}

class PurchaseOrderForm extends StatefulWidget {
  const PurchaseOrderForm({
    super.key,
    required this.repository,
    required this.suppliers,
    required this.products,
    required this.locations,
    this.conversions = const {},
  });

  final PurchaseRepository repository;
  final List<Map<String, Object?>> suppliers;
  final List<Map<String, Object?>> products;
  final List<Map<String, Object?>> locations;
  final Map<String, List<ProductUnit>> conversions;

  @override
  State<PurchaseOrderForm> createState() => _PurchaseOrderFormState();
}

class _OrderLineDraft {
  _OrderLineDraft(this.product);

  String? product;
  ProductUnit? unit;
  double quantity = 1;
  double cost = 0;
  double tax = 0;
}

class _PurchaseOrderFormState extends State<PurchaseOrderForm> {
  final _operationKey = const Uuid().v4();
  late final List<_OrderLineDraft> _lines = [_newLine()];
  late String _supplier = widget.suppliers.first['id'] as String;
  String _reference = '';
  String? _notes;
  String? _destination;

  _OrderLineDraft _newLine() => _OrderLineDraft(
        widget.products.length == 1
            ? widget.products.single['id'] as String
            : null,
      );

  @override
  Widget build(BuildContext context) {
    return SaveDialog(
      permission: 'purchases.manage',
      title: 'Nouvelle commande',
      onSave: () async {
        await widget.repository.createPurchaseOrder(
          orderNumber: _reference,
          supplierId: _supplier,
          notes: _notes,
          destinationLocationId: _destination,
          operationKey: _operationKey,
          actor: SessionScope.of(context),
          lines: _lines
              .map((line) => PurchaseLineInput(
                    productId: line.product!,
                    quantity: line.quantity,
                    unitCost: line.cost,
                    conversionId: line.unit?.id,
                    taxRate: line.tax,
                  ))
              .toList(),
        );
      },
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          TextFormField(
            decoration:
                const InputDecoration(labelText: 'Référence de commande'),
            validator: requiredText,
            onSaved: (value) => _reference = value!.trim(),
          ),
          DropdownButtonFormField<String>(
            initialValue: _supplier,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Fournisseur'),
            items: widget.suppliers
                .map((supplier) => DropdownMenuItem(
                      value: supplier['id'] as String,
                      child: Text("${supplier['code']} · ${supplier['name']}",
                          overflow: TextOverflow.ellipsis),
                    ))
                .toList(),
            onChanged: (_) {},
            onSaved: (value) => _supplier = value!,
          ),
          workflowSelect(
              'Destination prévue',
              rowOptions(widget.locations, (row) => row['name'] as String),
              (value) => _destination = value,
              emptyLabel: 'Choisir lors de la réception'),
          for (final line in _lines) _lineFields(line),
          if (_lines.length < widget.products.length)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => setState(() => _lines.add(_newLine())),
                icon: const Icon(Icons.add),
                label: const Text('Ajouter une ligne'),
              ),
            ),
          TextFormField(
            maxLines: 2,
            decoration: const InputDecoration(labelText: 'Notes (facultatif)'),
            onSaved: (value) => _notes = value?.trim(),
          ),
        ],
      ),
    );
  }

  Widget _lineFields(_OrderLineDraft line) {
    return Column(
      key: ObjectKey(line),
      spacing: 8,
      children: [
        const Divider(),
        Row(
          children: [
            Expanded(
              child: DropdownButtonFormField<String>(
                initialValue: line.product,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Produit'),
                items: widget.products
                    .map((product) => DropdownMenuItem(
                          value: product['id'] as String,
                          child: Text("${product['sku']} · ${product['name']}",
                              overflow: TextOverflow.ellipsis),
                        ))
                    .toList(),
                onChanged: (value) => setState(() {
                  line.product = value;
                  line.unit = null;
                }),
                validator: (value) =>
                    value == null ? 'Sélectionner un produit' : null,
                onSaved: (value) => line.product = value,
              ),
            ),
            if (_lines.length > 1)
              IconButton(
                tooltip: 'Retirer cette ligne',
                onPressed: () => setState(() => _lines.remove(line)),
                icon: const Icon(Icons.remove_circle_outline),
              ),
          ],
        ),
        if (widget.conversions[line.product] case final units?
            when units.isNotEmpty)
          ProductUnitPicker(
            key: ValueKey(line.product),
            label: 'Unité d’achat',
            stockUnit: widget.products.firstWhere(
                (product) => product['id'] == line.product)['unit'] as String,
            units: units,
            selected: line.unit,
            onChanged: (unit) => setState(() => line.unit = unit),
          ),
        Row(
          spacing: 12,
          children: [
            Expanded(
              child: TextFormField(
                initialValue: '1',
                decoration:
                    const InputDecoration(labelText: 'Quantité commandée'),
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                validator: positiveQuantity,
                onSaved: (value) => line.quantity = parseDecimal(value)!,
              ),
            ),
            Expanded(
              child: TextFormField(
                initialValue: '0',
                decoration: InputDecoration(
                  labelText: 'Coût unitaire',
                  helperText:
                      line.unit == null ? null : 'Pour 1 ${line.unit!.name}',
                  helperMaxLines: 2,
                ),
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                validator: (value) {
                  final cost = parseDecimal(value);
                  return cost == null || cost < 0
                      ? 'Saisir un coût valide'
                      : null;
                },
                onSaved: (value) => line.cost = parseDecimal(value)!,
              ),
            ),
          ],
        ),
        workflowNumber('Taxe (%)', (value) => line.tax = value,
            initial: '0', maximum: 100),
      ],
    );
  }
}

double remainingQuantity(Map<String, Object?> line) =>
    (line['quantity_ordered'] as num).toDouble() -
    (line['quantity_received'] as num).toDouble();

class PurchaseReceiptForm extends StatelessWidget {
  const PurchaseReceiptForm({
    super.key,
    required this.repository,
    required this.orderId,
    required this.lines,
    required this.locations,
    this.defaultLocation,
    this.lots = const [],
  });

  final PurchaseRepository repository;
  final String orderId;
  final List<Map<String, Object?>> lines;
  final List<Map<String, Object?>> locations;
  final String? defaultLocation;
  final List<Map<String, Object?>> lots;

  @override
  Widget build(BuildContext context) {
    var location = locations.any((row) => row['id'] == defaultLocation)
        ? defaultLocation!
        : locations.first['id'] as String;
    var reference = '';
    String? note, receiver;
    final quantities = <String, double>{};
    final lotIds = <String, String>{};
    final key = const Uuid().v4();
    final actor = SessionScope.of(context);
    return SaveDialog(
      permission: 'purchases.manage',
      title: 'Réception de commande',
      submitLabel: 'Enregistrer la réception',
      onSave: () async {
        await repository.receivePurchase(
          purchaseOrderId: orderId,
          receiptNumber: reference,
          locationId: location,
          quantities: quantities,
          quantitiesInOrderUnits: true,
          note: note,
          receivedBy: receiver,
          lotIds: lotIds,
          actor: actor,
          operationKey: key,
        );
      },
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          TextFormField(
            decoration:
                const InputDecoration(labelText: 'Référence de réception'),
            validator: requiredText,
            onSaved: (value) => reference = value!.trim(),
          ),
          DropdownButtonFormField<String>(
            initialValue: location,
            isExpanded: true,
            decoration:
                const InputDecoration(labelText: 'Emplacement de réception'),
            items: locations
                .map((row) => DropdownMenuItem(
                      value: row['id'] as String,
                      child: Text(row['name'] as String),
                    ))
                .toList(),
            onChanged: (_) {},
            onSaved: (value) => location = value!,
          ),
          workflowText('Personne ayant réceptionné',
              (value) => receiver = nonEmpty(value)),
          const Text(
              'Indiquez les quantités reçues. Laissez les autres lignes vides.'),
          for (final (line, unit)
              in lines.map((line) => (line, OrderLineUnit.fromRow(line))))
            TextFormField(
              decoration: InputDecoration(
                labelText: line['product_name'] as String,
                helperText:
                    "Reste ${quantityText(unit.displayQuantity(remainingQuantity(line)))} ${unit.name} à recevoir",
              ),
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              validator: (value) => value == null || value.trim().isEmpty
                  ? null
                  : positiveQuantity(value),
              onSaved: (value) {
                final id = line['id'] as String;
                final quantity = parseDecimal(value);
                if (quantity == null) {
                  quantities.remove(id);
                } else {
                  quantities[id] = quantity;
                }
              },
            ),
          for (final line in lines)
            if (lots.any((lot) => lot['product_id'] == line['product_id']))
              workflowSelect(
                  'Lot · ${line['product_name']}',
                  rowOptions(
                      lots.where(
                          (lot) => lot['product_id'] == line['product_id']),
                      (lot) => lot['lot_number'] as String), (value) {
                final id = line['id'] as String;
                if (value == null) {
                  lotIds.remove(id);
                } else {
                  lotIds[id] = value;
                }
              }, emptyLabel: 'Sans lot'),
          TextFormField(
            decoration: const InputDecoration(labelText: 'Note (facultatif)'),
            onSaved: (value) => note = value?.trim(),
          ),
        ],
      ),
    );
  }
}
