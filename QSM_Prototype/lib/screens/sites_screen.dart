import 'package:flutter/material.dart';

import '../data/app_database.dart';
import '../data/currency_settings.dart';
import '../data/sales_repository.dart';
import '../data/site_repository.dart';
import '../data/stock_repository.dart';
import '../models/site_material_input.dart';
import '../widgets/save_dialog.dart';
import '../widgets/workflow_widgets.dart';

const _siteStatuses = {
  'ACTIVE': 'Actif',
  'ON_HOLD': 'Suspendu',
  'COMPLETED': 'Terminé',
  'CANCELLED': 'Annulé',
};

enum _SiteMovement {
  dispatch('Affecter du matériel'),
  consumption('Consommer'),
  materialReturn('Retourner au stock');

  const _SiteMovement(this.label);
  final String label;
}

class SitesScreen extends StatelessWidget {
  const SitesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final db = AppDatabase.instance.db;
    final sites = SiteRepository(db);
    final sales = SalesRepository(db);
    return WorkflowPage<(List<DatabaseRow>, List<DatabaseRow>)>(
      title: 'Chantiers',
      writePermission: 'sites.manage',
      load: () => (sites.listSites(), sales.searchCustomers('')).wait,
      content: (context, data, reload) {
        final (rows, clients) = data;
        return workflowList([
          workflowAction('Nouveau chantier', Icons.add,
              () => _create(context, sites, clients, reload)),
        ], [
          if (rows.isEmpty) const ListTile(title: Text('Aucun chantier.')),
          for (final row in rows)
            ListTile(
              title: Text("${row['site_code']} · ${row['name']}"),
              subtitle: Text([
                _siteStatuses[row['status']],
                row['customer_name'],
                row['address']
              ]
                  .whereType<String>()
                  .where((value) => value.isNotEmpty)
                  .join(' · ')),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                await Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => _SiteWorkScreen(
                      repository: sites, id: row['id'] as String),
                ));
                reload();
              },
            ),
        ]);
      },
    );
  }

  Future<void> _create(BuildContext context, SiteRepository sites,
      List<DatabaseRow> clients, VoidCallback reload) async {
    var code = '',
        name = '',
        address = '',
        manager = '',
        phone = '',
        notes = '';
    String? customer;
    if (await workflowForm(context, 'Nouveau chantier', [
      workflowText('Code du chantier', (value) => code = value, required: true),
      workflowText('Nom du chantier', (value) => name = value, required: true),
      workflowSelect(
          'Client',
          rowOptions(clients, (row) => row['name'] as String),
          (value) => customer = value,
          emptyLabel: 'Aucun client'),
      workflowText('Adresse', (value) => address = value),
      workflowText('Responsable', (value) => manager = value),
      workflowText('Téléphone du responsable', (value) => phone = value),
      workflowText('Notes', (value) => notes = value),
    ], () async {
      await sites.createSite(
          code: code,
          name: name,
          customerId: customer,
          address: nonEmpty(address),
          managerName: nonEmpty(manager),
          managerPhone: nonEmpty(phone),
          notes: nonEmpty(notes));
    })) reload();
  }
}

typedef _SiteData = (
  List<DatabaseRow>,
  List<DatabaseRow>,
  List<DatabaseRow>,
  double,
  String
);

class _SiteWorkScreen extends StatelessWidget {
  const _SiteWorkScreen({required this.repository, required this.id});

  final SiteRepository repository;
  final String id;

  @override
  Widget build(BuildContext context) => WorkflowPage<_SiteData>(
        title: 'Suivi du chantier',
        writePermission: 'sites.manage',
        load: () async {
          final (sites, balances, history, cost) = await (
            repository.listSites(siteId: id),
            repository.siteBalances(id),
            repository.siteHistory(id),
            repository.estimatedSiteCost(id),
          ).wait;
          return (sites, balances, history, cost,
              await configuredCurrencyCode(repository.db));
        },
        content: (context, data, reload) {
          final (sites, balances, history, cost, currencyCode) = data;
          final site = sites.single;
          final status = site['status'] as String;
          return workflowList([
            if (status == 'ACTIVE')
              for (final movement in _SiteMovement.values)
                workflowAction(
                    movement.label,
                    Icons.swap_horiz,
                    movement != _SiteMovement.dispatch && balances.isEmpty
                        ? null
                        : () => _move(context, movement, balances, currencyCode, reload)),
            workflowAction('Changer le statut', Icons.edit_outlined,
                () => _change(context, status, reload)),
          ], [
            Text("${site['name']} · ${_siteStatuses[status]}",
                style: Theme.of(context).textTheme.titleLarge),
            Text('Coût net affecté estimé  ${cost.toStringAsFixed(2)} $currencyCode'),
            const Divider(),
            Text('Disponible sur le chantier',
                style: Theme.of(context).textTheme.titleMedium),
            if (balances.isEmpty)
              const ListTile(title: Text('Aucun matériel disponible.')),
            for (final row in balances)
              ListTile(
                title: Text("${row['sku']} · ${row['product_name']}"),
                trailing: Text(
                    "${quantityText(row['available_quantity'] as num)} ${row['unit']}"),
              ),
            const Divider(),
            Text('Historique', style: Theme.of(context).textTheme.titleMedium),
            if (history.isEmpty)
              const ListTile(title: Text('Aucun mouvement.')),
            for (final row in history)
              ListTile(
                title: Text(row['product_name'] as String),
                subtitle: Text([
                  switch (row['transaction_type']) {
                    'DISPATCH' => 'Affectation',
                    'RETURN' => 'Retour',
                    'CONSUMPTION' => 'Consommation',
                    _ => row['transaction_type'] as String,
                  },
                  row['stock_location_name'],
                  row['reference'],
                  row['note'],
                  row['created_at'].toString().split('T').first,
                ].whereType<String>().join(' · ')),
                trailing: Text(
                    "${quantityText(row['quantity'] as num)} ${row['unit']}"),
              ),
          ]);
        },
      );

  Future<void> _change(
      BuildContext context, String current, VoidCallback reload) async {
    var status = current;
    if (await workflowForm(
        context,
        'Statut du chantier',
        [
          workflowSelect('Statut', _siteStatuses, (value) => status = value!,
              initial: current),
        ],
        () => repository.setSiteStatus(id, status))) reload();
  }

  Future<void> _move(BuildContext context, _SiteMovement movement,
      List<DatabaseRow> balances, String currencyCode, VoidCallback reload) async {
    try {
      final stock = StockRepository();
      final isDispatch = movement == _SiteMovement.dispatch;
      final isConsumption = movement == _SiteMovement.consumption;
      final products = isDispatch
          ? rowOptions(
              await stock.products(), (row) => "${row['sku']} · ${row['name']}")
          : rowOptions(
              balances, (row) => "${row['sku']} · ${row['product_name']}",
              idColumn: 'product_id');
      final locations = isConsumption
          ? <String, String>{}
          : rowOptions(await stock.locations(), (row) => row['name'] as String);
      if (!context.mounted) return;
      if (products.isEmpty || (!isConsumption && locations.isEmpty)) {
        throw StateError(
            'Un produit et un emplacement de stock sont nécessaires.');
      }
      var product = products.keys.first, location = locations.keys.firstOrNull;
      var quantity = 1.0, cost = 0.0;
      var reference = '', note = '';
      if (await workflowForm(context, movement.label, [
        workflowSelect('Produit', products, (value) => product = value!,
            initial: product),
        if (!isConsumption)
          workflowSelect(
              isDispatch ? 'Emplacement de départ' : 'Emplacement de retour',
              locations,
              (value) => location = value!,
              initial: location),
        workflowNumber('Quantité', (value) => quantity = value,
            initial: '1', positive: true),
        workflowNumber('Coût unitaire ($currencyCode)', (value) => cost = value, initial: '0'),
        if (!isConsumption)
          workflowText('Référence', (value) => reference = value),
        workflowText('Note', (value) => note = value),
      ], () async {
        if (isConsumption) {
          await repository.recordConsumption(
              siteId: id,
              productId: product,
              quantity: quantity,
              unitCost: cost,
              note: nonEmpty(note));
          return;
        }
        final input = SiteMaterialInput(
            productId: product,
            stockLocationId: location!,
            quantity: quantity,
            unitCost: cost,
            note: nonEmpty(note));
        if (isDispatch) {
          await repository.dispatchMaterial(
              siteId: id, input: input, reference: nonEmpty(reference));
        } else {
          await repository.returnMaterial(
              siteId: id, input: input, reference: nonEmpty(reference));
        }
      })) reload();
    } catch (error) {
      workflowError(context, error);
    }
  }
}
