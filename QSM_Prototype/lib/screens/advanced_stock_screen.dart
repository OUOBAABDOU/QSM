import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../data/inventory_repository.dart';
import '../data/security_repository.dart';
import '../data/stock_repository.dart';
import '../data/stock_traceability.dart';
import '../widgets/save_dialog.dart';
import '../widgets/workflow_widgets.dart';

typedef _Options = (Map<String, String>, Map<String, String>);
typedef _Lines = List<DatabaseRow>;

Future<_Options> _options() async {
  final repository = StockRepository();
  final (products, locations) =
      await (repository.products(), repository.locations()).wait;
  return (
    rowOptions(products, (row) => "${row['sku']} · ${row['name']}"),
    rowOptions(locations, (row) => row['name'] as String)
  );
}

const _statuses = {
  'COUNTING': 'Comptage en cours',
  'POSTED': 'Validé',
  'DRAFT': 'Brouillon',
  'SHIPPED': 'Expédié',
  'PARTIALLY_RECEIVED': 'Réception partielle',
  'RECEIVED': 'Reçu',
  'CANCELLED': 'Annulé',
};

String _partLabel(DatabaseRow part) => [
      if (part['lot_number'] case final String lot) 'Lot $lot',
      if (part['serial_number'] case final String serial) 'Série $serial',
      if (part['lot_number'] == null && part['serial_number'] == null)
        'Stock sans lot ni série',
      'Reste ${quantityText(part['remaining'] as num)}',
    ].join(' · ');

class AdvancedStockScreen extends StatelessWidget {
  const AdvancedStockScreen({super.key, required this.session});
  final QsmSession session;

  @override
  Widget build(BuildContext context) => DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
            title: const Text('Stocks avancés'),
            bottom: const TabBar(tabs: [
              Tab(text: 'Inventaires'),
              Tab(text: 'Transferts'),
              Tab(text: 'Lots et séries'),
            ])),
        body: TabBarView(children: [
          _Counts(repository: InventoryRepository(session)),
          _Transfers(repository: InventoryRepository(session)),
          _Trace(repository: StockTraceability(session)),
        ]),
      ));
}

class _Counts extends StatelessWidget {
  const _Counts({required this.repository});
  final InventoryRepository repository;

  @override
  Widget build(BuildContext context) => WorkflowPage<(_Lines, _Options)>(
        load: () => (repository.counts(), _options()).wait,
        content: (context, data, reload) {
          final (counts, (products, locations)) = data;
          return workflowList([
            if (repository.session.can('stock.adjust')) ...[
              workflowAction(
                  'Ouvrir un inventaire',
                  Icons.playlist_add,
                  products.isEmpty || locations.isEmpty
                      ? null
                      : () => _open(context, products, locations, reload)),
              workflowAction(
                  'Ajuster le stock',
                  Icons.tune,
                  products.isEmpty || locations.isEmpty
                      ? null
                      : () => _adjust(context, products, locations)),
            ],
          ], [
            if (counts.isEmpty)
              const ListTile(title: Text('Aucun inventaire.')),
            for (final row in counts)
              ListTile(
                title: Text(row['number'] as String),
                subtitle: Text(
                    "${row['location_name']} · ${_statuses[row['status']]}"),
                trailing: const Icon(Icons.chevron_right),
                onTap: () async {
                  await Navigator.of(context).push(MaterialPageRoute<void>(
                      builder: (_) => _CountDetails(
                          repository: repository, id: row['id'] as String)));
                  reload();
                },
              ),
          ]);
        },
      );

  Future<void> _open(BuildContext context, Map<String, String> products,
      Map<String, String> locations, VoidCallback reload) async {
    var number = '', location = locations.keys.first;
    String? product;
    final key = const Uuid().v4();
    if (await workflowForm(context, 'Ouvrir un inventaire', [
      workflowText('Référence', (value) => number = value, required: true),
      workflowSelect('Emplacement', locations, (value) => location = value!,
          initial: location),
      workflowSelect('Périmètre', products, (value) => product = value,
          emptyLabel: 'Tous les produits actifs'),
    ], () async {
      await repository.openCount(number, location,
          product == null ? products.keys.toList() : [product!], key);
    }, submitLabel: 'Ouvrir')) reload();
  }

  Future<void> _adjust(BuildContext context, Map<String, String> products,
      Map<String, String> locations) async {
    var product = products.keys.first,
        location = locations.keys.first,
        direction = 'IN',
        reason = '';
    var amount = 0.0;
    final key = const Uuid().v4();
    final saved = await workflowForm(context, 'Ajuster le stock', [
      workflowSelect('Type', const {'IN': 'Ajouter', 'OUT': 'Retirer'},
          (value) => direction = value!,
          initial: direction),
      workflowSelect('Produit', products, (value) => product = value!,
          initial: product),
      workflowSelect('Emplacement', locations, (value) => location = value!,
          initial: location),
      workflowNumber('Quantité', (value) => amount = value, positive: true),
      workflowText('Motif', (value) => reason = value, required: true),
    ], () async {
      await repository.adjustment(
          product, location, direction == 'IN' ? amount : -amount, reason, key);
    });
    if (saved && context.mounted)
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Ajustement enregistré.')));
  }
}

class _CountDetails extends StatelessWidget {
  const _CountDetails({required this.repository, required this.id});
  final InventoryRepository repository;
  final String id;

  @override
  Widget build(BuildContext context) => WorkflowPage<(_Lines, _Lines)>(
        title: 'Comptage physique',
        load: () => (repository.counts(), repository.countLines(id)).wait,
        content: (context, data, reload) {
          final (counts, lines) = data;
          final row = counts.singleWhere((row) => row['id'] == id);
          final editable = row['status'] == 'COUNTING' &&
              repository.session.can('stock.adjust');
          return workflowList([
            if (editable) ...[
              workflowAction('Valider l’inventaire', Icons.check,
                  () => _close(context, false, reload)),
              workflowAction('Annuler l’inventaire', Icons.close,
                  () => _close(context, true, reload)),
            ],
          ], [
            Text(
                "${row['number']} · ${row['location_name']} · ${_statuses[row['status']]}"),
            for (final line in lines)
              ListTile(
                title: Text("${line['sku']} · ${line['product_name']}"),
                subtitle: Text(
                    "Théorique ${quantityText(line['theoretical_quantity'] as num)} ${line['unit']} · "
                    "compté ${line['counted_quantity'] == null ? 'à saisir' : quantityText(line['counted_quantity'] as num)}"),
                trailing: editable
                    ? TextButton(
                        onPressed: () => _count(context, line, reload),
                        child: const Text('Compter'))
                    : null,
              ),
          ]);
        },
      );

  Future<void> _count(
      BuildContext context, DatabaseRow line, VoidCallback reload) async {
    final value = line['counted_quantity'] as num?;
    var counted = value?.toDouble() ?? 0,
        reason = line['note'] as String? ?? '';
    if (await workflowForm(
        context,
        'Comptage · ${line['product_name']}',
        [
          workflowNumber('Quantité comptée', (value) => counted = value,
              initial: value == null ? null : quantityText(value)),
          workflowText('Motif si écart', (value) => reason = value,
              initial: reason),
        ],
        () => repository.count(
            id, line['id'] as String, counted, nonEmpty(reason)))) reload();
  }

  Future<void> _close(
      BuildContext context, bool cancel, VoidCallback reload) async {
    if (await workflowForm(
        context,
        cancel ? 'Annuler l’inventaire' : 'Valider l’inventaire',
        [
          Text(cancel
              ? 'Ce comptage sera clôturé sans mouvement.'
              : 'Les écarts justifiés seront inscrits dans le stock.'),
        ],
        () => repository.closeCount(id, cancel: cancel),
        submitLabel: 'Confirmer')) reload();
  }
}

class _Transfers extends StatelessWidget {
  const _Transfers({required this.repository});
  final InventoryRepository repository;

  @override
  Widget build(BuildContext context) => WorkflowPage<(_Lines, _Options)>(
        load: () => (repository.transfers(), _options()).wait,
        content: (context, data, reload) {
          final (transfers, (products, locations)) = data;
          return workflowList([
            if (repository.session.can('stock.adjust'))
              workflowAction(
                  'Nouveau transfert',
                  Icons.add,
                  products.isEmpty || locations.length < 2
                      ? null
                      : () => _create(context, products, locations, reload)),
          ], [
            if (transfers.isEmpty)
              const ListTile(title: Text('Aucun transfert.')),
            for (final row in transfers)
              ListTile(
                title: Text(row['number'] as String),
                subtitle: Text(
                    "${row['source']} → ${row['destination']} · ${_statuses[row['status']]}"),
                trailing: const Icon(Icons.chevron_right),
                onTap: () async {
                  await Navigator.of(context).push(MaterialPageRoute<void>(
                      builder: (_) => _TransferDetails(
                          repository: repository, id: row['id'] as String)));
                  reload();
                },
              ),
          ]);
        },
      );

  Future<void> _create(BuildContext context, Map<String, String> products,
      Map<String, String> locations, VoidCallback reload) async {
    var number = '', from = locations.keys.first, to = locations.keys.last;
    final quantities = <String, double>{};
    final key = const Uuid().v4();
    if (await workflowForm(context, 'Nouveau transfert', [
      workflowText('Référence', (value) => number = value, required: true),
      workflowSelect(
          'Emplacement de départ', locations, (value) => from = value!,
          initial: from),
      workflowSelect('Destination', locations, (value) => to = value!,
          initial: to),
      const Text(
          'Indique les quantités à transférer. Les lignes vides seront ignorées.'),
      for (final entry in products.entries)
        workflowNumber(entry.value, (value) => quantities[entry.key] = value,
            positive: true, allowEmpty: true),
    ], () async {
      await repository.openTransfer(
          number,
          from,
          to,
          {
            for (final item in quantities.entries)
              if (item.value > 0) item.key: item.value
          },
          key);
    })) reload();
  }
}

class _TransferDetails extends StatelessWidget {
  const _TransferDetails({required this.repository, required this.id});
  final InventoryRepository repository;
  final String id;

  @override
  Widget build(BuildContext context) => WorkflowPage<(_Lines, _Lines)>(
        title: 'Suivi du transfert',
        load: () => (repository.transfers(), repository.transferLines(id)).wait,
        content: (context, data, reload) {
          final (headers, lines) = data;
          final row = headers.singleWhere((row) => row['id'] == id);
          final status = row['status'];
          final canWrite = repository.session.can('stock.adjust');
          return workflowList([
            if (status == 'DRAFT' && canWrite) ...[
              workflowAction('Expédier', Icons.local_shipping_outlined,
                  () => _ship(context, false, reload)),
              workflowAction('Annuler le transfert', Icons.close,
                  () => _ship(context, true, reload)),
            ],
          ], [
            Text(
                "${row['number']} · ${row['source']} → ${row['destination']} · ${_statuses[status]}"),
            for (final line in lines)
              ListTile(
                title: Text(line['product_name'] as String),
                subtitle: Text(
                    "${quantityText(line['received'] as num)} sur ${quantityText(line['quantity'] as num)} ${line['unit']} reçus"),
                trailing: canWrite &&
                        {'SHIPPED', 'PARTIALLY_RECEIVED'}.contains(status) &&
                        (line['received'] as num) < (line['quantity'] as num)
                    ? TextButton(
                        onPressed: () => _receive(context, line, reload),
                        child: const Text('Réceptionner'))
                    : null,
              ),
          ]);
        },
      );

  Future<void> _ship(
      BuildContext context, bool cancel, VoidCallback reload) async {
    if (await workflowForm(
        context,
        cancel ? 'Annuler le transfert' : 'Expédier le transfert',
        [
          if (!cancel)
            const Text('Le stock sera débité à l’emplacement de départ.'),
        ],
        () => cancel ? repository.cancelTransfer(id) : repository.ship(id),
        submitLabel: 'Confirmer')) reload();
  }

  Future<void> _receive(
      BuildContext context, DatabaseRow line, VoidCallback reload) async {
    try {
      final lineId = line['id'] as String;
      final parts = await repository.transitParts(lineId);
      if (!context.mounted) return;
      if (parts.isEmpty) throw StateError('Aucun article restant en transit.');
      var selected = '0', quantity = 0.0;
      final key = const Uuid().v4();
      if (await workflowForm(context, 'Réception de transfert', [
        workflowSelect(
            'Stock en transit',
            {
              for (var i = 0; i < parts.length; i++)
                i.toString(): _partLabel(parts[i])
            },
            (value) => selected = value!,
            initial: selected),
        workflowNumber('Quantité reçue', (value) => quantity = value,
            positive: true),
      ], () async {
        final part = parts[int.parse(selected)];
        await repository.receive(id, lineId, quantity, key,
            lotId: part['lot_id'] as String?,
            serialId: part['serial_id'] as String?);
      })) reload();
    } catch (error) {
      workflowError(context, error);
    }
  }
}

class _Trace extends StatelessWidget {
  const _Trace({required this.repository});
  final StockTraceability repository;

  @override
  Widget build(BuildContext context) =>
      WorkflowPage<(_Lines, _Lines, _Lines, _Options)>(
        load: () => (
          repository.lots(),
          repository.serials(),
          repository.expiries(),
          _options()
        ).wait,
        content: (context, data, reload) {
          final (lots, serials, expiries, (products, locations)) = data;
          return workflowList([
            if (repository.session.can('stock.adjust')) ...[
              workflowAction(
                  'Créer un lot',
                  Icons.add,
                  products.isEmpty
                      ? null
                      : () => _lot(context, products, reload)),
              workflowAction(
                  'Identifier le stock existant',
                  Icons.qr_code,
                  products.isEmpty || locations.isEmpty
                      ? null
                      : () => _identify(
                          context, products, locations, lots, reload)),
              workflowAction(
                  'Seuils et péremption',
                  Icons.tune,
                  products.isEmpty || locations.isEmpty
                      ? null
                      : () =>
                          _thresholds(context, products, locations, reload)),
            ],
          ], [
            Text('Lots', style: Theme.of(context).textTheme.titleMedium),
            if (lots.isEmpty)
              const ListTile(title: Text('Aucun lot enregistré.')),
            for (final lot in lots)
              ListTile(
                  title: Text("${lot['lot_number']} · ${lot['product_name']}"),
                  subtitle: lot['expiry_date'] == null
                      ? null
                      : Text("Péremption ${lot['expiry_date']}")),
            const Divider(),
            Text('Numéros de série',
                style: Theme.of(context).textTheme.titleMedium),
            if (serials.isEmpty)
              const ListTile(title: Text('Aucun numéro de série enregistré.')),
            for (final row in serials)
              ListTile(
                  title:
                      Text("${row['serial_number']} · ${row['product_name']}"),
                  subtitle: Text(row['location_name'] as String? ??
                      (const {
                            'SOLD': 'Vendu',
                            'IN_TRANSIT': 'En transit',
                            'OUT': 'Sorti'
                          }[row['status']] ??
                          'Hors stock'))),
            const Divider(),
            Text('Alertes de péremption',
                style: Theme.of(context).textTheme.titleMedium),
            if (expiries.isEmpty)
              const ListTile(title: Text('Aucun lot en stock à signaler.')),
            for (final row in expiries)
              ListTile(
                  title: Text("${row['lot_number']} · ${row['product_name']}"),
                  subtitle: Text(
                      "${row['location_name']} · ${row['expiry_date']} · ${_expiryStatus(row['expiry_date'])}"),
                  trailing: Text(
                      "${quantityText(row['quantity'] as num)} ${row['unit']}")),
          ]);
        },
      );

  String _expiryStatus(Object? value) {
    final expiry = DateTime.tryParse(value?.toString() ?? '');
    if (expiry == null) return 'Date à vérifier';
    final today = DateTime.now();
    final days = DateTime(expiry.year, expiry.month, expiry.day)
        .difference(DateTime(today.year, today.month, today.day))
        .inDays;
    if (days < 0) return 'Périmé depuis ${-days} jour(s)';
    if (days == 0) return 'Expire aujourd’hui';
    return 'Expire dans $days jour(s)';
  }

  Future<void> _lot(BuildContext context, Map<String, String> products,
      VoidCallback reload) async {
    var product = products.keys.first, number = '', expiry = '';
    if (await workflowForm(context, 'Créer un lot', [
      workflowSelect('Produit', products, (value) => product = value!,
          initial: product),
      workflowText('Numéro de lot', (value) => number = value, required: true),
      workflowText('Péremption (AAAA-MM-JJ)', (value) => expiry = value),
    ], () async {
      await repository.createLot(product, number, expiry: nonEmpty(expiry));
    })) reload();
  }

  Future<void> _identify(BuildContext context, Map<String, String> products,
      Map<String, String> locations, _Lines lots, VoidCallback reload) async {
    var product = products.keys.first,
        location = locations.keys.first,
        serial = '';
    String? lotId;
    var quantity = 1.0;
    final key = const Uuid().v4();
    if (await workflowForm(
        context,
        'Identifier le stock existant',
        [
          workflowSelect('Produit', products, (value) => product = value!,
              initial: product),
          workflowSelect('Emplacement', locations, (value) => location = value!,
              initial: location),
          workflowSelect(
              'Lot',
              rowOptions(lots,
                  (row) => "${row['lot_number']} · ${row['product_name']}"),
              (value) => lotId = value,
              emptyLabel: 'Sans lot'),
          workflowText('Numéro de série', (value) => serial = value),
          workflowNumber('Quantité', (value) => quantity = value,
              initial: '1', positive: true),
        ],
        () => repository.identifyStock(
            product: product,
            location: location,
            quantity: quantity,
            lotId: lotId,
            serial: nonEmpty(serial),
            key: key))) reload();
  }

  Future<void> _thresholds(BuildContext context, Map<String, String> products,
      Map<String, String> locations, VoidCallback reload) async {
    var product = products.keys.first,
        location = locations.keys.first,
        maximum = '',
        days = '30';
    var minimum = 0.0;
    if (await workflowForm(context, 'Seuils et péremption', [
      workflowSelect('Produit', products, (value) => product = value!,
          initial: product),
      workflowSelect('Emplacement', locations, (value) => location = value!,
          initial: location),
      workflowNumber('Seuil minimum', (value) => minimum = value, initial: '0'),
      workflowText('Seuil maximum (facultatif)', (value) => maximum = value),
      workflowText('Jours avant la péremption', (value) => days = value,
          required: true, initial: days),
    ], () async {
      final parsed = parseDecimal(maximum), delay = int.tryParse(days);
      if ((maximum.isNotEmpty && parsed == null) || delay == null)
        throw ArgumentError('Seuil maximum et délai invalides.');
      await repository.setThresholds(product, location, minimum, parsed, delay);
    })) reload();
  }
}
