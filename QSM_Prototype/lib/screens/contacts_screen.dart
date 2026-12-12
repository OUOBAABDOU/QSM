import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../core/format/qsm_money_formatter.dart';
import '../data/contacts_repository.dart';
import '../data/money.dart';
import '../data/security_repository.dart';
import '../data/store_sync_repository.dart';
import '../widgets/workflow_widgets.dart';

const _roles = {'CUSTOMER': 'Client', 'SUPPLIER': 'Fournisseur'};
const _types = {'PERSON': 'Particulier', 'COMPANY': 'Entreprise'};
String _money(int amount) => QsmMoneyFormatter.formatMinor(amount);

class ContactsScreen extends StatelessWidget {
  const ContactsScreen({super.key, required this.session});
  final QsmSession session;

  @override
  Widget build(BuildContext context) {
    final repository = ContactsRepository(session);
    return WorkflowPage<(List<DatabaseRow>, List<DatabaseRow>, bool)>(
      title: 'Contacts et crédits',
      refresh: StoreSyncRepository.updates,
      load: () => (
        repository.parties(),
        session.can('customers.manage')
            ? repository.customerSubmissions()
            : Future.value(<DatabaseRow>[]),
        repository.usesHostForClients(),
      ).wait,
      content: (context, data, reload) {
        final (items, pending, guest) = data;
        return workflowList([
          if (session.can('customers.manage') ||
              session.can('contacts.manage') && session.can('suppliers.manage'))
            workflowAction('Nouveau contact', Icons.person_add_outlined,
                () => _create(context, repository, guest, reload)),
        ], [
          for (final row in pending)
            ListTile(
              leading: Icon(row['state'] == 'REVIEW'
                  ? Icons.warning_amber_outlined
                  : Icons.sync),
              title: Text("Client ${row['reference']}"),
              subtitle: Text(switch (row['state']) {
                'REVIEW' => "À vérifier · ${row['review_reason']}",
                'SYNCED' => 'Validé sur l’hôte · fiche en cours de réception',
                _ => 'En attente d’envoi',
              }),
            ),
          if (items.isEmpty && pending.isEmpty)
            const ListTile(title: Text('Aucun contact.')),
          for (final row in items)
            ListTile(
              title: Text(
                  "${row['display_name']} · ${row['customer_code'] ?? row['party_code']}"),
              subtitle: Text([
                _roleNames(row),
                if (_hasRole(row, 'CUSTOMER'))
                  guest
                      ? "Créance du magasin ${_money(row['shared_receivable'] as int)}"
                      : "Créance ${_money(row['receivable'] as int)}",
                if (_hasRole(row, 'SUPPLIER'))
                  "Dette ${_money(row['payable'] as int)}",
              ].join(' · ')),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                await Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => _ContactStatement(
                        repository: repository, contact: row, guest: guest)));
                reload();
              },
            ),
        ]);
      },
    );
  }

  String _roleNames(DatabaseRow row) => (row['roles'] as String? ?? '')
      .split(',')
      .map((role) => _roles[role] ?? role)
      .join(' et ');

  Future<void> _create(BuildContext context, ContactsRepository repo,
      bool guest, VoidCallback reload) async {
    final supplier =
        session.can('contacts.manage') && session.can('suppliers.manage');
    final options = {
      if (session.can('customers.manage')) 'CUSTOMER': 'Client',
      if (supplier) 'SUPPLIER': 'Fournisseur',
      if (!guest && session.can('customers.manage') && supplier)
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

bool _hasRole(DatabaseRow row, String role) =>
    (row['roles'] as String? ?? '').split(',').contains(role);

class _ContactStatement extends StatelessWidget {
  const _ContactStatement(
      {required this.repository, required this.contact, required this.guest});
  final ContactsRepository repository;
  final DatabaseRow contact;
  final bool guest;

  String get _id => contact['id'] as String;

  @override
  Widget build(BuildContext context) =>
      WorkflowPage<(List<DatabaseRow>, List<DatabaseRow>, int?)>(
        title: contact['display_name'] as String,
        refresh: StoreSyncRepository.updates,
        load: () => (
          repository.statement(_id),
          repository.addresses(_id),
          repository.customerLimit(_id),
        ).wait,
        content: (context, data, reload) {
          final (statement, addresses, limit) = data;
          final canManage = repository.session.can('contacts.manage');
          var sharedBalance = 0, localBalance = 0;
          for (final row in statement.where((row) => row['role'] == 'CUSTOMER')) {
            if (row['from_store'] == 1) {
              sharedBalance += row['amount'] as int;
            } else {
              localBalance += row['amount'] as int;
            }
          }
          final roles = {
            if (!guest && _hasRole(contact, 'CUSTOMER')) 'CUSTOMER': 'Client',
            if (_hasRole(contact, 'SUPPLIER')) 'SUPPLIER': 'Fournisseur',
          };
          return workflowList([
            if (canManage && roles.isNotEmpty)
              workflowAction('Solde initial', Icons.post_add,
                  () => _opening(context, roles, reload)),
            if (canManage && (!guest || limit == null))
              workflowAction('Ajouter une adresse', Icons.place_outlined,
                  () => _address(context, reload)),
            if (!guest && canManage && limit != null &&
                repository.session.can('customers.manage'))
              workflowAction('Modifier le plafond', Icons.edit_outlined,
                  () => _limit(context, limit, reload)),
          ], [
            if (contact['phone'] case final String phone) Text(phone),
            if (contact['email'] case final String email) Text(email),
            for (final address in addresses)
              Text([address['line1'], address['city']]
                  .whereType<String>()
                  .join(' · ')),
            if (limit != null)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(guest
                    ? 'Créance du magasin ${_money(sharedBalance)}'
                    : 'Créance ${_money(sharedBalance + localBalance)}'),
                subtitle: Text(limit == 0
                    ? 'Aucun plafond de crédit'
                    : 'Plafond ${_money(limit)}'),
              ),
            if (guest && localBalance != 0)
              Text('Solde sur cet appareil ${_money(localBalance)}'),
            const Divider(),
            if (statement.isEmpty)
              const ListTile(title: Text('Aucune écriture.')),
            for (final item in statement)
              ListTile(
                title: Text(item['description'] as String),
                subtitle: Text([
                  _roles[item['role']],
                  if (guest && item['role'] == 'CUSTOMER' && item['from_store'] == 0)
                    'Sur cet appareil',
                  item['date'].toString().split('T').first,
                  if (item['due_on'] case final String due) 'Échéance $due',
                  if (item['credit_remaining'] case final int amount)
                    'Reste à régler ${_money(amount)}',
                ].whereType<String>().join(' · ')),
                trailing: Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    children: [
                      Text(_money(item['amount'] as int)),
                      if (canManage && roles.containsKey(item['role']) &&
                          (item['remaining'] as int) > 0)
                        TextButton(
                            onPressed: () => _settle(context, item, reload),
                            child: const Text('Régler')),
                    ]),
              ),
          ]);
        },
      );

  Future<void> _opening(BuildContext context, Map<String, String> roles,
      VoidCallback reload) async {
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

  Future<void> _limit(BuildContext context, int current, VoidCallback reload) async {
    var amount = current;
    if (await workflowForm(context, 'Plafond de crédit', [
      const Text('Saisis zéro pour un compte sans plafond.'),
      workflowMoney('Plafond en FCFA', (value) => amount = value, initial: current),
    ], () => repository.setCreditLimit(_id, amount))) reload();
  }

  Future<void> _settle(
      BuildContext context, DatabaseRow item, VoidCallback reload) async {
    var method = 'cash', amount = 0;
    final key = const Uuid().v4();
    if (await workflowForm(context, 'Régler le solde initial', [
      Text('Reste à régler ${_money(item['remaining'] as int)}'),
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
