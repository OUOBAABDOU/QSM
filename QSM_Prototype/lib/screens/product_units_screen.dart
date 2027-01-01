import 'package:flutter/material.dart';

import '../core/format/qsm_money_formatter.dart';
import '../data/app_database.dart';
import '../data/currency_settings.dart';
import '../data/money.dart';
import '../data/product_units_repository.dart';
import '../data/security_repository.dart';
import '../models/product.dart';
import '../models/product_unit.dart';
import '../widgets/product_unit_picker.dart';
import '../widgets/session_scope.dart';
import '../widgets/workflow_widgets.dart';

class ProductUnitsScreen extends StatelessWidget {
  const ProductUnitsScreen({super.key, required this.product});

  final Product product;

  @override
  Widget build(BuildContext context) {
    final repository = ProductUnitsRepository(AppDatabase.instance.db);
    final actor = SessionScope.of(context);
    return WorkflowPage<(List<ProductUnit>, String)>(
      title: 'Conversions d’unités',
      writePermission: 'products.manage',
      load: () async {
        await actor?.check('products.manage');
        return (await repository.list(productId: product.id),
            await configuredCurrencyCode(AppDatabase.instance.db));
      },
      content: (context, data, reload) {
        final (units, currencyCode) = data;
        return workflowList([
        workflowAction('Consigne · ${product.unit}', Icons.recycling,
            () => _editBase(context, repository, actor, currencyCode, reload)),
        workflowAction('Ajouter une conversion', Icons.add,
            () => _edit(context, repository, actor, currencyCode, reload)),
      ], [
        Text(product.name, style: Theme.of(context).textTheme.titleMedium),
        Text('Unité de stock · ${product.unit}'),
        if (units.isEmpty)
          const ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('Aucune conversion définie.')),
        for (final unit in units)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(conversionText(unit, product.unit)),
            subtitle: Text('Consigne : ${QsmMoneyFormatter.formatMinor(unit.consignmentMinor, currencyCode: currencyCode)}'),
            trailing: PopupMenuButton<bool>(
              tooltip: 'Options de conversion',
              onSelected: (edit) => edit
                  ? _edit(context, repository, actor, currencyCode, reload, existing: unit)
                  : _remove(context, repository, actor, reload, unit),
              itemBuilder: (_) => const [
                PopupMenuItem(value: true, child: Text('Modifier')),
                PopupMenuItem(value: false, child: Text('Retirer')),
              ],
            ),
          ),
      ]);
      },
    );
  }

  Future<void> _edit(
    BuildContext context,
    ProductUnitsRepository repository,
    QsmSession? actor,
    String currencyCode,
    VoidCallback reload, {
    ProductUnit? existing,
  }) async {
    var name = existing?.name ?? '';
    var factor = existing?.stockFactor ?? 0.0;
    var deposit = existing == null ? 0.0 : existing.consignmentMinor / 100;
    if (await workflowForm(
      context,
      existing == null ? 'Nouvelle conversion' : 'Modifier la conversion',
      [
        workflowText('Nom de l’unité (ex. carton)', (value) => name = value,
            required: true, initial: name),
        workflowNumber(
          'Quantité en unité de stock',
          (value) => factor = value,
          initial: existing?.stockFactor.toString(),
          positive: true,
          helper: 'Pour une unité saisie, en ${product.unit}',
        ),
        workflowNumber('Consigne par unité (${product.unit}, $currencyCode)', (value) => deposit = value,
            initial: deposit.toStringAsFixed(2), helper: '0 si le contenant n’est pas consigné.'),
      ],
      () async {
        await repository.save(
          productId: product.id,
          name: name,
          stockFactor: factor,
          consignmentMinor: amountInMinorUnits(deposit),
          previousId: existing?.id,
          actor: actor,
        );
      },
    )) {
      reload();
    }
  }

  Future<void> _editBase(BuildContext context, ProductUnitsRepository repository,
      QsmSession? actor, String currencyCode, VoidCallback reload) async {
    final rows = await AppDatabase.instance.db.query('products', columns: ['consignment_minor'],
        where: 'id = ?', whereArgs: [product.id]);
    var amount = rows.isEmpty ? 0.0 : (rows.single['consignment_minor'] as num).toDouble() / 100;
    if (await workflowForm(context, 'Consigne · ${product.unit}', [
      workflowNumber('Montant par ${product.unit} ($currencyCode)', (value) => amount = value,
          initial: amount.toStringAsFixed(2), helper: '0 si le contenant n’est pas consigné.'),
    ], () async => repository.saveBaseConsignment(productId: product.id,
        amountMinor: amountInMinorUnits(amount), actor: actor))) reload();
  }

  Future<void> _remove(
    BuildContext context,
    ProductUnitsRepository repository,
    QsmSession? actor,
    VoidCallback reload,
    ProductUnit unit,
  ) async {
    if (await workflowForm(
      context,
      'Retirer cette conversion ?',
      [Text('Unité « ${unit.name} » · ${product.name}')],
      () => repository.remove(unit, actor: actor),
      submitLabel: 'Retirer',
    )) {
      reload();
    }
  }
}
