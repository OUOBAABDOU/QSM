import 'package:flutter/material.dart';

import '../data/app_database.dart';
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
    return WorkflowPage<List<ProductUnit>>(
      title: 'Conversions d’unités',
      writePermission: 'products.manage',
      load: () async {
        await actor?.check('products.manage');
        return repository.list(productId: product.id);
      },
      content: (context, units, reload) => workflowList([
        workflowAction('Ajouter une conversion', Icons.add,
            () => _edit(context, repository, actor, reload)),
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
            trailing: PopupMenuButton<bool>(
              tooltip: 'Options de conversion',
              onSelected: (edit) => edit
                  ? _edit(context, repository, actor, reload, existing: unit)
                  : _remove(context, repository, actor, reload, unit),
              itemBuilder: (_) => const [
                PopupMenuItem(value: true, child: Text('Modifier')),
                PopupMenuItem(value: false, child: Text('Retirer')),
              ],
            ),
          ),
      ]),
    );
  }

  Future<void> _edit(
    BuildContext context,
    ProductUnitsRepository repository,
    QsmSession? actor,
    VoidCallback reload, {
    ProductUnit? existing,
  }) async {
    var name = existing?.name ?? '';
    var factor = existing?.stockFactor ?? 0.0;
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
      ],
      () async {
        await repository.save(
          productId: product.id,
          name: name,
          stockFactor: factor,
          previousId: existing?.id,
          actor: actor,
        );
      },
    )) {
      reload();
    }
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
