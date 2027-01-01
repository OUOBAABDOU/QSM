import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../core/format/qsm_money_formatter.dart';
import '../core/network/qsm_api_client.dart';
import '../data/currency_settings.dart';
import '../data/security_repository.dart';
import '../data/store_device_repository.dart';
import '../data/store_offline_migration.dart';
import '../data/store_offline_stock.dart';
import '../widgets/store_sync_panel.dart';
import '../widgets/workflow_widgets.dart';

typedef _Row = Map<String, Object?>;
typedef _StoreControl = ({
  List<_Row> registers,
  List<_Row> balances,
  List<_Row> quotas,
  List<_Row> conflicts,
});

List<_Row> _rows(Object? data) => (data as List).map(storeObject).toList();

String _registerKey(_Row row) => "${row['device_id']}/${row['register_id']}";
String _stockKey(_Row row) => "${row['product_id']}/${row['location_id']}";
String _registerLabel(_Row row) => "${row['device_name']} · ${row['name']}";
String _stockLabel(_Row row) =>
    "${row['sku']} · ${row['product_name']} · ${row['location_code']}";

String _quantity(Object? value) {
  final micros = StoreOfflineStock.parseMicros(value);
  return micros == null ? '—' : StoreOfflineStock.quantityText(micros);
}

class StoreControlScreen extends StatefulWidget {
  const StoreControlScreen({super.key, required this.session});
  final QsmSession session;

  @override
  State<StoreControlScreen> createState() => _StoreControlScreenState();
}

class _StoreControlScreenState extends State<StoreControlScreen> {
  _StoreControl? _data;
  String _address = '';
  String _login = '';

  Future<void> _ownerAction(
    String title, {
    List<Widget> fields = const [],
    Future<void> Function(QsmApiClient api, String token)? send,
    required String submit,
  }) async {
    final session = widget.session;
    final links = await session.repository.db.query('qsm_store_devices',
        where: 'device_id = ?', whereArgs: [session.deviceId]);
    if (!mounted) return;
    final link = links.singleOrNull;
    var address =
        _address.isEmpty ? (link?['address'] as String? ?? '') : _address;
    var login = _login.isEmpty
        ? (link?['role'] == 'OWNER' ? link!['login'] as String : 'proprietaire')
        : _login;
    var password = '';
    _StoreControl? result;
    final saved = await workflowForm(context, title, [
      ...fields,
      workflowText('Adresse du serveur QSM', (value) => address = value,
          initial: address, required: true),
      workflowText('Compte propriétaire du serveur', (value) => login = value,
          initial: login, required: true),
      storeServerPassword((value) => password = value),
    ], () async {
      await session.check(manageStoreSyncPermission);
      try {
        result = await withStoreAuthentication(
          (address: address, login: login, password: password),
          (api, token) async {
            await send?.call(api, token);
            final stock = storeObject(
                await api.send('GET', '/offline-stock', token: token));
            final conflicts =
                await api.send('GET', '/store-conflicts', token: token);
            return (
              registers: _rows(stock['registers']),
              balances: _rows(stock['stock']),
              quotas: _rows(stock['quotas']),
              conflicts: _rows(conflicts),
            );
          },
          fingerprint: link?['tls_fingerprint'] as String?,
        );
      } finally {
        password = '';
      }
    }, permission: manageStoreSyncPermission, submitLabel: submit);
    if (saved && mounted) {
      setState(() {
        _data = result;
        _address = address;
        _login = login;
      });
    }
  }

  Future<void> _grant(_StoreControl data) async {
    final registers = {
      for (final row in data.registers) _registerKey(row): row
    };
    final stocks = {
      for (final row in data.balances)
        if ((StoreOfflineStock.parseMicros(row['free_qty']) ?? 0) > 0)
          _stockKey(row): row,
    };
    var register = registers.keys.first;
    var stock = stocks.keys.first;
    var quantity = '';
    final key = const Uuid().v4();
    await _ownerAction('Attribuer du stock à une caisse',
        fields: [
          workflowSelect(
              'Caisse',
              registers.map((key, row) => MapEntry(key, _registerLabel(row))),
              (value) => register = value!,
              initial: register),
          workflowSelect(
              'Article et emplacement',
              stocks.map((key, row) => MapEntry(key,
                  "${_stockLabel(row)} · ${_quantity(row['free_qty'])} libres")),
              (value) => stock = value!,
              initial: stock),
          TextFormField(
            decoration:
                const InputDecoration(labelText: 'Quantité à attribuer'),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            validator: (value) => (StoreOfflineStock.parseMicros(
                            value?.trim().replaceAll(',', '.')) ??
                        0) <=
                    0
                ? 'Saisis une quantité positive avec six décimales au maximum'
                : null,
            onSaved: (value) => quantity = value!.trim().replaceAll(',', '.'),
          ),
          const Text(
              'La caisse pourra vendre cette quantité après sa prochaine synchronisation.'),
        ],
        submit: 'Confirmer l’attribution', send: (api, token) async {
      final selected = registers[register]!;
      final balance = stocks[stock]!;
      await api.send('POST', '/offline-stock/grants',
          token: token,
          idempotencyKey: key,
          body: {
            'device_id': selected['device_id'],
            'register_id': selected['register_id'],
            'product_id': balance['product_id'],
            'location_id': balance['location_id'],
            'quantity': quantity,
          });
    });
  }

  Future<void> _decision(_Row conflict) async {
    var decision = 'RESOLVED';
    var note = '';
    await _ownerAction('Consigner la décision',
        fields: [
          Text(conflict['reference'] as String),
          workflowSelect(
              'Décision',
              {
                'RESOLVED': 'Rapprochement effectué',
                if (conflict['retryable'] == true)
                  'RETRY': 'Relancer le même envoi',
              },
              (value) => decision = value!,
              initial: decision),
          workflowText('Motif de la décision', (value) => note = value,
              required: true),
          const Text(
              'La décision et l’opération d’origine restent consultables dans le journal.'),
        ],
        submit: 'Confirmer la décision', send: (api, token) async {
      await api.send('POST', "/store-conflicts/${conflict['id']}/decision",
          token: token, body: {'decision': decision, 'note': note});
    });
  }

  Future<void> _details(_Row conflict, Map<String, _Row> balances) async {
    final currencyCode =
        await configuredCurrencyCode(widget.session.repository.db);
    final evidence = storeObject(conflict['evidence']);
    final movements = _rows(evidence['stock'] ?? const []);
    final payments = _rows(evidence['payments'] ?? const []);
    await workflowDetails(context, conflict['reference'] as String, [
      Text("${conflict['author']} · ${conflict['device_name']}"),
      Text(conflict['reason'] as String),
      for (final row in movements)
        Text([
          row['sku'] ??
              balances[_stockKey(row)]?['sku'] ??
              'Article à identifier',
          row['location_code'] ?? balances[_stockKey(row)]?['location_code'],
          if (StoreOfflineStock.parseMicros(row['quantity']) case final micros?)
            StoreOfflineStock.quantityText(micros)
          else
            row['quantity'],
        ].whereType<String>().join(' · ')),
      if (evidence['stock_count'] case final int count)
        Text('${movements.length} mouvements affichés sur $count'),
      for (final payment in payments)
        if (payment['amount_minor'] case final int amount)
          Text('Encaissement de ${QsmMoneyFormatter.formatMinor(amount, currencyCode: currencyCode)}'),
      if (evidence['payment_count'] case final int count)
        Text('${payments.length} encaissements affichés sur $count'),
      if (conflict['decision'] != null)
        Text(
            "${_decisionLabel(conflict['decision'])} · ${conflict['decision_note']}"),
    ]);
  }

  String _decisionLabel(Object? decision) => switch (decision) {
        'RETRY' => 'Renvoi demandé',
        'RESOLVED' => 'Rapprochement consigné',
        _ => 'À valider',
      };

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final text = Theme.of(context).textTheme;
    final registers = {
      for (final row in data?.registers ?? const <_Row>[])
        _registerKey(row): row
    };
    final balances = {
      for (final row in data?.balances ?? const <_Row>[]) _stockKey(row): row
    };
    return Scaffold(
      appBar: AppBar(title: const Text('Synchronisation du magasin')),
      body: workflowList([
        workflowAction(
            data == null ? 'Ouvrir la gestion' : 'Actualiser',
            Icons.refresh,
            () => _ownerAction('Connexion au magasin',
                submit: 'Afficher le journal')),
        if (data != null)
          workflowAction(
              'Attribuer du stock',
              Icons.inventory_2_outlined,
              registers.isNotEmpty &&
                      balances.values.any((row) =>
                          (StoreOfflineStock.parseMicros(row['free_qty']) ??
                              0) >
                          0)
                  ? () => _grant(data)
                  : null),
      ], [
        if (data == null)
          const Text(
              'Connecte-toi au PC avec le compte propriétaire du magasin.')
        else ...[
          Text('Stock réservé aux caisses', style: text.titleMedium),
          if (registers.isEmpty)
            const ListTile(
                subtitle: Text(
                    'Synchronise une première fois chaque appareil de caisse pour le retrouver ici.'))
          else if (data.quotas.isEmpty)
            const ListTile(
                subtitle: Text('Aucun stock attribué à une caisse.')),
          for (final quota in data.quotas)
            ListTile(
              title: Text(balances.containsKey(_stockKey(quota))
                  ? _stockLabel(balances[_stockKey(quota)]!)
                  : 'Stock du magasin'),
              subtitle: Text(registers.containsKey(_registerKey(quota))
                  ? _registerLabel(registers[_registerKey(quota)]!)
                  : 'Caisse inactive'),
              trailing: Text(StoreOfflineStock.quantityText(
                (StoreOfflineStock.parseMicros(quota['granted_qty']) ?? 0) -
                    (StoreOfflineStock.parseMicros(quota['used_qty']) ?? 0),
              )),
            ),
          const Divider(),
          Text('Conflits de synchronisation', style: text.titleMedium),
          if (data.conflicts.isEmpty)
            const ListTile(subtitle: Text('Aucun conflit signalé.')),
          for (final conflict in data.conflicts)
            ListTile(
              title: Text(
                  "${conflict['reference']} · ${_decisionLabel(conflict['decision'])}"),
              subtitle: Text("${conflict['author']} · ${conflict['reason']}"),
              trailing: conflict['decision'] == null
                  ? TextButton(
                      onPressed: () => _decision(conflict),
                      child: const Text('Décider'))
                  : const Icon(Icons.chevron_right),
              onTap: () => _details(conflict, balances),
            ),
        ],
      ]),
    );
  }
}
