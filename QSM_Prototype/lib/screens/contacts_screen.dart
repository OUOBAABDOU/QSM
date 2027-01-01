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
String _money(int amount, String currencyCode) =>
    QsmMoneyFormatter.formatMinor(amount, currencyCode: currencyCode);

String? _dueState(String value, int? remaining) {
  if (remaining == null || remaining <= 0) return null;
  final due = DateTime.tryParse(value);
  if (due == null) return 'Échéance à vérifier';
  final days = DateUtils.dateOnly(due)
      .difference(DateUtils.dateOnly(DateTime.now()))
      .inDays;
  if (days < 0) return 'En retard de ${-days} jour(s) · échéance $value';
  if (days == 0) return 'Échéance aujourd’hui · $value';
  return 'Échéance dans $days jour(s) · $value';
}

class ContactsScreen extends StatelessWidget {
  const ContactsScreen({super.key, required this.session});
  final QsmSession session;

  @override
  Widget build(BuildContext context) {
    final repository = ContactsRepository(session);
    return WorkflowPage<(List<DatabaseRow>, List<DatabaseRow>, bool, String)>(
      title: 'Contacts et crédits',
      refresh: StoreSyncRepository.updates,
      load: () => (
        repository.parties(),
        session.can('customers.manage')
            ? repository.customerSubmissions()
            : Future.value(<DatabaseRow>[]),
        repository.usesHostForClients(),
        repository.currencyCode(),
      ).wait,
      content: (context, data, reload) {
        final (items, pending, guest, currencyCode) = data;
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
                      ? "Créance du magasin ${_money(row['shared_receivable'] as int, currencyCode)}"
                      : "Créance ${_money(row['receivable'] as int, currencyCode)}",
                if (_hasRole(row, 'SUPPLIER'))
                  "Dette ${_money(row['payable'] as int, currencyCode)}",
              ].join(' · ')),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                await Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => _ContactStatement(
                        repository: repository,
                        contact: row,
                        guest: guest,
                        currencyCode: currencyCode)));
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
      {required this.repository,
      required this.contact,
      required this.guest,
      required this.currencyCode});
  final ContactsRepository repository;
  final DatabaseRow contact;
  final bool guest;
  final String currencyCode;

  String get _id => contact['id'] as String;

  @override
  Widget build(BuildContext context) =>
      WorkflowPage<(List<DatabaseRow>, List<DatabaseRow>, int?, int)>(
        title: contact['display_name'] as String,
        refresh: StoreSyncRepository.updates,
        load: () => (
          repository.statement(_id),
          repository.addresses(_id),
          repository.customerLimit(_id),
          repository.availableConsignmentCredit(_id),
        ).wait,
        content: (context, data, reload) {
          final (statement, addresses, limit, consignmentCredit) = data;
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
          final isCustomer = _hasRole(contact, 'CUSTOMER');
          final isSupplier = _hasRole(contact, 'SUPPLIER');
          final canEdit = !guest && (isCustomer && !isSupplier
              ? repository.session.can('customers.manage')
              : repository.session.can('contacts.manage') &&
                  (!isCustomer || repository.session.can('customers.manage')) &&
                  (!isSupplier || repository.session.can('suppliers.manage')));
          return workflowList([
            if (canEdit)
              workflowAction('Modifier la fiche', Icons.edit_outlined,
                  () => _editContact(context, reload)),
            if (canManage && roles.isNotEmpty)
              workflowAction('Solde initial', Icons.post_add,
                  () => _opening(context, roles, currencyCode, reload)),
            if (canManage && (!guest || limit == null))
              workflowAction('Ajouter une adresse', Icons.place_outlined,
                  () => _address(context, reload)),
            if (!guest && canManage && limit != null &&
                repository.session.can('customers.manage'))
              workflowAction('Modifier le plafond', Icons.edit_outlined,
                  () => _limit(context, limit, currencyCode, reload)),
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
                    ? 'Créance du magasin ${_money(sharedBalance, currencyCode)}'
                    : 'Créance ${_money(sharedBalance + localBalance, currencyCode)}'),
                subtitle: Text(limit == 0
                    ? 'Aucun plafond de crédit'
                    : 'Plafond ${_money(limit, currencyCode)}'),
              ),
            if (_hasRole(contact, 'CUSTOMER') && consignmentCredit > 0)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.recycling_outlined),
                title: const Text('Crédit de consigne disponible'),
                trailing: Text(_money(consignmentCredit, currencyCode)),
              ),
            if (guest && localBalance != 0)
              Text('Solde sur cet appareil ${_money(localBalance, currencyCode)}'),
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
                  if (item['due_on'] case final String due)
                    _dueState(due, item['remaining'] as int?),
                  if (item['credit_remaining'] case final int amount)
                    'Reste à régler ${_money(amount, currencyCode)}',
                ].whereType<String>().join(' · ')),
                trailing: Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    children: [
                      Text(_money(item['amount'] as int, currencyCode)),
                      if (canManage && roles.containsKey(item['role']) &&
                          (item['remaining'] as int) > 0)
                        TextButton(
                            onPressed: () => _settle(context, item, currencyCode, reload),
                            child: const Text('Régler')),
                    ]),
              ),
          ]);
        },
      );

  Future<void> _editContact(BuildContext context, VoidCallback reload) async {
    var code = contact['party_code'] as String;
    var name = contact['display_name'] as String;
    var type = contact['party_type'] as String;
    var phone = contact['phone'] as String? ?? '';
    var email = contact['email'] as String? ?? '';
    if (await workflowForm(context, 'Modifier la fiche', [
      workflowText('Code', (value) => code = value,
          initial: code, required: true),
      workflowText('Nom', (value) => name = value,
          initial: name, required: true),
      workflowSelect('Type', _types, (value) => type = value!, initial: type),
      workflowText('Téléphone', (value) => phone = value, initial: phone),
      workflowText('Courriel', (value) => email = value, initial: email),
    ], () async {
      await repository.updateParty(
        partyId: _id,
        code: code,
        name: name,
        type: type,
        phone: nonEmpty(phone),
        email: nonEmpty(email),
      );
    })) {
      reload();
    }
  }

  Future<void> _opening(BuildContext context, Map<String, String> roles,
      String currencyCode, VoidCallback reload) async {
    var role = roles.keys.first, reason = '';
    var amount = 0;
    final key = const Uuid().v4();
    if (await workflowForm(context, 'Solde initial', [
      workflowSelect('Compte', roles, (value) => role = value!, initial: role),
      workflowMoney('Montant restant dû ($currencyCode)', (value) => amount = value,
          positive: true),
      workflowText('Motif', (value) => reason = value, required: true),
    ], () async {
      await repository.openingEntry(_id, role, amount, reason, key);
    })) reload();
  }

  Future<void> _limit(BuildContext context, int current, String currencyCode,
      VoidCallback reload) async {
    var amount = current;
    if (await workflowForm(context, 'Plafond de crédit', [
      const Text('Saisis zéro pour un compte sans plafond.'),
      workflowMoney('Plafond en $currencyCode', (value) => amount = value, initial: current),
    ], () => repository.setCreditLimit(_id, amount))) reload();
  }

  Future<void> _settle(
      BuildContext context, DatabaseRow item, String currencyCode,
      VoidCallback reload) async {
    var method = 'cash', amount = 0;
    final key = const Uuid().v4();
    if (await workflowForm(context, 'Régler le solde initial', [
      Text('Reste à régler ${_money(item['remaining'] as int, currencyCode)}'),
      workflowMoney('Montant ($currencyCode)', (value) => amount = value, positive: true),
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
