import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../data/contacts_repository.dart';
import '../data/money.dart';
import '../data/security_repository.dart';
import '../widgets/workflow_widgets.dart';

const _roles = {'CUSTOMER': 'Client', 'SUPPLIER': 'Fournisseur'};
const _types = {'PERSON': 'Particulier', 'COMPANY': 'Entreprise'};

class ContactsScreen extends StatelessWidget {
  const ContactsScreen({super.key, required this.session});
  final QsmSession session;

  @override
  Widget build(BuildContext context) {
    final repository = ContactsRepository(session);
    return WorkflowPage<List<DatabaseRow>>(
      title: 'Contacts et crédits',
      load: repository.parties,
      content: (context, items, reload) => workflowList([
        if (session.can('customers.manage') || session.can('suppliers.manage'))
          workflowAction('Nouveau contact', Icons.person_add_outlined,
              () => _create(context, repository, reload)),
      ], [
        if (items.isEmpty) const ListTile(title: Text('Aucun contact.')),
        for (final row in items)
          ListTile(
            title: Text("${row['display_name']} · ${row['party_code']}"),
            subtitle: Text(
                "${_roleNames(row)} · créance ${formatAmount(row['receivable'] as int)} · dette ${formatAmount(row['payable'] as int)}"),
            trailing: const Icon(Icons.chevron_right),
            onTap: () async {
              await Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) =>
                      _ContactStatement(repository: repository, contact: row)));
              reload();
            },
          ),
      ]),
    );
  }

  String _roleNames(DatabaseRow row) => (row['roles'] as String? ?? '')
      .split(',')
      .map((role) => _roles[role] ?? role)
      .join(' et ');

  Future<void> _create(BuildContext context, ContactsRepository repo,
      VoidCallback reload) async {
    final options = {
      if (session.can('customers.manage')) 'CUSTOMER': 'Client',
      if (session.can('suppliers.manage')) 'SUPPLIER': 'Fournisseur',
      if (session.can('customers.manage') && session.can('suppliers.manage'))
        'BOTH': 'Client et fournisseur',
    };
    var code = '',
        name = '',
        phone = '',
        email = '',
        address = '',
        role = options.keys.first,
        type = 'PERSON';
    if (await workflowForm(context, 'Nouveau contact', [
      workflowText('Code', (value) => code = value, required: true),
      workflowText('Nom', (value) => name = value, required: true),
      workflowSelect('Rôle', options, (value) => role = value!, initial: role),
      workflowSelect('Type', _types, (value) => type = value!, initial: type),
      workflowText('Téléphone', (value) => phone = value),
      workflowText('Courriel', (value) => email = value),
      workflowText('Adresse', (value) => address = value),
    ], () async {
      await repo.createParty(
          code: code,
          name: name,
          type: type,
          roles: role == 'BOTH' ? _roles.keys.toSet() : {role},
          phone: nonEmpty(phone),
          email: nonEmpty(email),
          address: nonEmpty(address));
    })) reload();
  }
}

class _ContactStatement extends StatelessWidget {
  const _ContactStatement({required this.repository, required this.contact});
  final ContactsRepository repository;
  final DatabaseRow contact;

  String get _id => contact['id'] as String;

  @override
  Widget build(BuildContext context) =>
      WorkflowPage<(List<DatabaseRow>, List<DatabaseRow>)>(
        title: contact['display_name'] as String,
        load: () => (repository.statement(_id), repository.addresses(_id)).wait,
        content: (context, data, reload) {
          final (statement, addresses) = data;
          return workflowList([
            workflowAction('Solde initial', Icons.post_add,
                () => _opening(context, reload)),
            workflowAction('Ajouter une adresse', Icons.place_outlined,
                () => _address(context, reload)),
          ], [
            if (contact['phone'] case final String phone) Text(phone),
            if (contact['email'] case final String email) Text(email),
            for (final address in addresses)
              Text([address['line1'], address['city']]
                  .whereType<String>()
                  .join(' · ')),
            const Divider(),
            if (statement.isEmpty)
              const ListTile(title: Text('Aucune écriture.')),
            for (final item in statement)
              ListTile(
                title: Text(item['description'] as String),
                subtitle: Text(
                    "${_roles[item['role']]} · ${item['date'].toString().split('T').first}"),
                trailing: Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    children: [
                      Text(formatAmount(item['amount'] as int)),
                      if ((item['remaining'] as int) > 0)
                        TextButton(
                            onPressed: () => _settle(context, item, reload),
                            child: const Text('Régler')),
                    ]),
              ),
          ]);
        },
      );

  Future<void> _opening(BuildContext context, VoidCallback reload) async {
    final roles = {
      for (final role in (contact['roles'] as String).split(','))
        role: _roles[role]!
    };
    var role = roles.keys.first, reason = '';
    var amount = 0;
    final key = const Uuid().v4();
    if (await workflowForm(context, 'Solde initial', [
      workflowSelect('Compte', roles, (value) => role = value!, initial: role),
      workflowMoney('Montant restant dû', (value) => amount = value,
          positive: true),
      workflowText('Motif', (value) => reason = value, required: true),
    ], () async {
      await repository.openingEntry(_id, role, amount, reason, key);
    })) reload();
  }

  Future<void> _settle(
      BuildContext context, DatabaseRow item, VoidCallback reload) async {
    var method = 'cash', amount = 0;
    final key = const Uuid().v4();
    if (await workflowForm(context, 'Régler le solde initial', [
      Text('Reste à régler ${formatAmount(item['remaining'] as int)}'),
      workflowMoney('Montant', (value) => amount = value, positive: true),
      workflowSelect(
          'Mode de règlement', paymentMethods, (value) => method = value!,
          initial: method),
    ], () async {
      await repository.settle(_id, item['id'] as String, amount, method, key);
    })) reload();
  }

  Future<void> _address(BuildContext context, VoidCallback reload) async {
    var line = '', city = '';
    if (await workflowForm(
        context,
        'Ajouter une adresse',
        [
          workflowText('Adresse', (value) => line = value, required: true),
          workflowText('Ville', (value) => city = value),
        ],
        () => repository.addAddress(_id, line, nonEmpty(city)))) reload();
  }
}
