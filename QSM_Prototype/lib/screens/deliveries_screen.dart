import 'package:flutter/material.dart';

import '../data/app_database.dart';
import '../data/delivery_repository.dart';
import '../data/sales_repository.dart';
import '../models/delivery_line_input.dart';
import '../widgets/save_dialog.dart';
import '../widgets/workflow_widgets.dart';

const _partnerTypes = {
  'INTERNAL_DRIVER': 'Livreur interne',
  'EXTERNAL_CARRIER': 'Transporteur externe'
};
const _statuses = {
  'PREPARING': 'Préparée',
  'IN_TRANSIT': 'En cours',
  'DELIVERED': 'Livrée',
  'FAILED': 'En échec',
  'CANCELLED': 'Annulée',
};
const _actions = {
  'PREPARING': 'Repréparer',
  'IN_TRANSIT': 'Marquer le départ',
  'DELIVERED': 'Confirmer la réception',
  'FAILED': 'Signaler un échec',
  'CANCELLED': 'Annuler la livraison',
};

typedef _DeliveriesData = (
  List<DatabaseRow>,
  List<DatabaseRow>,
  List<DatabaseRow>
);

class DeliveriesScreen extends StatelessWidget {
  const DeliveriesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final db = AppDatabase.instance.db;
    final deliveries = DeliveryRepository(db);
    final sales = SalesRepository(db);
    return WorkflowPage<_DeliveriesData>(
      title: 'Livraisons',
      writePermission: 'deliveries.manage',
      load: () => (
        deliveries.listDeliveries(),
        deliveries.partners(),
        sales.listDocuments(type: 'SALE', status: 'VALIDATED')
      ).wait,
      content: (context, data, reload) {
        final (rows, partners, sales) = data;
        return workflowList([
          workflowAction(
              'Nouvelle livraison',
              Icons.local_shipping_outlined,
              sales.isEmpty
                  ? null
                  : () => _newDelivery(
                      context, deliveries, sales, partners, reload)),
          workflowAction('Nouveau prestataire', Icons.person_add_outlined,
              () => _newPartner(context, deliveries, reload)),
        ], [
          if (sales.isEmpty)
            const Text('Validez une vente pour préparer une livraison.'),
          if (rows.isEmpty) const ListTile(title: Text('Aucune livraison.')),
          for (final row in rows)
            ListTile(
              title: Text(row['delivery_number'] as String),
              subtitle: Text([
                row['sale_number'],
                _statuses[row['status']],
                row['delivery_partner'],
              ].whereType<String>().join(' · ')),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                await Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => _DeliveryScreen(
                      repository: deliveries, id: row['id'] as String),
                ));
                reload();
              },
            ),
          const Divider(),
          Text('Prestataires', style: Theme.of(context).textTheme.titleMedium),
          if (partners.isEmpty)
            const ListTile(title: Text('Aucun prestataire.')),
          for (final partner in partners)
            ListTile(
              title: Text(partner['name'] as String),
              subtitle: Text(_partnerTypes[partner['partner_type']]!),
            ),
        ]);
      },
    );
  }

  Future<void> _newPartner(BuildContext context, DeliveryRepository repository,
      VoidCallback reload) async {
    var type = 'INTERNAL_DRIVER',
        name = '',
        phone = '',
        company = '',
        vehicle = '';
    if (await workflowForm(context, 'Nouveau prestataire', [
      workflowSelect(
          'Type de prestataire', _partnerTypes, (value) => type = value!,
          initial: type),
      workflowText('Nom du prestataire', (value) => name = value,
          required: true),
      workflowText('Téléphone', (value) => phone = value),
      workflowText('Entreprise', (value) => company = value),
      workflowText('Véhicule', (value) => vehicle = value),
    ], () async {
      await repository.createPartner(
          type: type,
          name: name,
          phone: nonEmpty(phone),
          companyName: nonEmpty(company),
          vehicleInfo: nonEmpty(vehicle));
    })) reload();
  }

  Future<void> _newDelivery(
    BuildContext context,
    DeliveryRepository repository,
    List<DatabaseRow> sales,
    List<DatabaseRow> partners,
    VoidCallback reload,
  ) async {
    final saleOptions = rowOptions(
        sales,
        (row) =>
            "${row['document_number']} · ${row['customer_name'] ?? 'Client de passage'}");
    var sale = saleOptions.keys.first;
    final proceed = await workflowForm(
        context,
        'Choisir une vente validée',
        [
          workflowSelect('Vente', saleOptions, (value) => sale = value!,
              initial: sale),
        ],
        () async {},
        submitLabel: 'Continuer');
    if (!proceed || !context.mounted) return;
    try {
      final lines = await repository.availableLines(sale);
      if (!context.mounted) return;
      if (lines.isEmpty)
        throw StateError(
            'Toutes les lignes de cette vente sont déjà affectées à une livraison.');
      final partnerOptions =
          rowOptions(partners, (row) => row['name'] as String);
      String? partner;
      var number = '', address = '', recipient = '', phone = '', note = '';
      final quantities = <String, double>{};
      if (await workflowForm(context, 'Nouvelle livraison', [
        workflowText('Numéro de livraison', (value) => number = value,
            required: true),
        workflowText('Adresse de livraison', (value) => address = value,
            required: true),
        workflowSelect(
            'Prestataire', partnerOptions, (value) => partner = value,
            emptyLabel: 'À affecter'),
        workflowText('Destinataire', (value) => recipient = value),
        workflowText('Téléphone du destinataire', (value) => phone = value),
        const Text(
            'Indiquez les quantités à livrer. Les lignes vides seront ignorées.'),
        for (final line in lines)
          workflowNumber(
            "${line['sku']} · ${line['product_name']}",
            (value) => quantities[line['id'] as String] = value,
            positive: true,
            allowEmpty: true,
            helper:
                "Reste ${quantityText(line['remaining'] as num)} ${line['unit']} à livrer",
          ),
        workflowText('Note', (value) => note = value),
      ], () async {
        await repository.createDelivery(
            number: number,
            saleDocumentId: sale,
            address: address,
            partnerId: partner,
            recipientName: nonEmpty(recipient),
            recipientPhone: nonEmpty(phone),
            notes: nonEmpty(note),
            lines: [
              for (final entry in quantities.entries)
                if (entry.value > 0)
                  DeliveryLineInput(
                      saleLineId: entry.key, quantity: entry.value)
            ]);
      })) reload();
    } catch (error) {
      workflowError(context, error);
    }
  }
}

class _DeliveryScreen extends StatelessWidget {
  const _DeliveryScreen({required this.repository, required this.id});

  final DeliveryRepository repository;
  final String id;

  @override
  Widget build(BuildContext context) => WorkflowPage<_DeliveriesData>(
        title: 'Suivi de livraison',
        writePermission: 'deliveries.manage',
        load: () => (
          repository.listDeliveries(deliveryId: id),
          repository.deliveryLines(id),
          repository.deliveryHistory(id)
        ).wait,
        content: (context, data, reload) {
          final (rows, lines, history) = data;
          final row = rows.single;
          final status = row['status'] as String;
          final allowed = DeliveryRepository.transitions[status] ?? [];
          return workflowList([
            for (final status in allowed)
              workflowAction(_actions[status]!, Icons.arrow_forward,
                  () => _change(context, status, reload)),
          ], [
            Text("${row['delivery_number']} · ${_statuses[status]}",
                style: Theme.of(context).textTheme.titleLarge),
            Text(row['delivery_address'] as String),
            if (row['delivery_partner'] case final String name) Text(name),
            if (row['received_by'] case final String name)
              Text('Réception confirmée par $name'),
            for (final line in lines)
              ListTile(
                  title: Text(line['product_name'] as String),
                  subtitle: Text(line['sku'] as String),
                  trailing: Text(
                      "${quantityText(line['quantity'] as num)} ${line['unit']}")),
            const Divider(),
            Text('Historique', style: Theme.of(context).textTheme.titleMedium),
            for (final event in history)
              ListTile(
                title: Text(_statuses[event['new_status']] ??
                    event['new_status'].toString()),
                subtitle: Text([
                  event['event_at']
                      .toString()
                      .replaceFirst('T', ' ')
                      .split('.')
                      .first,
                  event['event_note']
                ].whereType<String>().join(' · ')),
              ),
          ]);
        },
      );

  Future<void> _change(
      BuildContext context, String status, VoidCallback reload) async {
    var name = '', note = '';
    if (await workflowForm(
        context,
        _actions[status]!,
        [
          if (status == 'DELIVERED')
            workflowText('Personne ayant réceptionné', (value) => name = value,
                required: true),
          workflowText('Note', (value) => note = value),
        ],
        () => repository.changeStatus(
            deliveryId: id,
            newStatus: status,
            receivedBy: nonEmpty(name),
            note: nonEmpty(note)),
        submitLabel: 'Confirmer')) reload();
  }
}
