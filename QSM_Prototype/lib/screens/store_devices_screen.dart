import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/network/mobile_store_invitation.dart';
import '../core/network/server_invitation.dart';
import '../data/security_repository.dart';
import '../data/store_device_repository.dart';
import '../data/store_starting_stock.dart';
import '../data/store_sync_repository.dart';
import '../widgets/barcode_scan_button.dart';
import '../widgets/qsm_code_image.dart';
import '../widgets/save_dialog.dart';
import '../widgets/store_sync_panel.dart';
import '../widgets/workflow_widgets.dart';

class StoreDevicesScreen extends StatelessWidget {
  StoreDevicesScreen({super.key, required QsmSession session})
      : repository = StoreDeviceRepository(session);

  final StoreDeviceRepository repository;

  @override
  Widget build(BuildContext context) => WorkflowPage<StoreDeviceState>(
        title: 'Appareils du magasin',
        load: repository.state,
        content: (context, state, reload) {
          final link = state.link;
          return workflowList([
            if (link?.fingerprint == null)
              workflowAction('Générer un code', Icons.vpn_key_outlined,
                  () => _issueCode(context, link)),
            if (BarcodeScanButton.isSupported)
              workflowAction('Scanner une invitation', Icons.qr_code_scanner,
                  () => _scan(context, reload, link)),
            if (link == null)
              workflowAction('Associer cet appareil', Icons.link_outlined,
                  () => _connect(context, reload))
            else
              workflowAction('Vérifier ou modifier l’adresse', Icons.wifi,
                  () => _connect(context, reload, link: link)),
            if (link != null && state.position == null)
              workflowAction(
                  state.stockDate == null
                      ? 'Reprendre le stock de départ'
                      : 'Vérifier le stock de départ',
                  Icons.inventory_2_outlined,
                  () => _import(context, link, reload,
                      verify: state.stockDate != null)),
          ], [
            if (link == null)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text(
                    'Demande un code d’association au propriétaire du magasin.'),
              )
            else ...[
              ListTile(
                title: Text('Associé à ${link.storeName}'),
                subtitle:
                    Text('${link.name} · ${link.login} · ${_role(link.role)}'),
              ),
              ListTile(
                title: const Text('Adresse du serveur'),
                subtitle: SelectableText(link.address),
              ),
              ListTile(
                title: const Text('Dernière connexion vérifiée'),
                subtitle: Text(_date(context, link.verifiedAt)),
              ),
            ],
            if (state.stockDate case final date?)
              ListTile(
                title: const Text('Stock de départ repris'),
                subtitle: Text(state.position == null
                    ? 'Vérification du solde requise pour synchroniser.'
                    : 'Solde du magasin au ${_date(context, date)}'),
              )
            else if (link != null)
              const ListTile(
                title: Text('Stock de départ à reprendre'),
                subtitle: Text(
                    'Sauvegarde la base locale dans Administration avant de choisir le stock du PC.'),
              ),
          ]);
        },
      );

  Future<void> _issueCode(BuildContext context, StoreDeviceLink? link) async {
    final access = _ServerFields(address: link?.address ?? '');
    var account = '';
    ({String code, DateTime expiresAt})? grant;
    final saved = await workflowForm(context, 'Générer un code d’association', [
      const Text('Connecte-toi avec le compte propriétaire du serveur.'),
      ...access.fields,
      workflowText('Compte à associer', (value) => account = value,
          required: true),
    ], () async {
      grant = await repository.issueCode(access.value, account);
    }, submitLabel: 'Générer');
    if (!saved || !context.mounted || grant == null) return;
    final issued = grant!;
    late final String payload;
    try {
      payload = ServerJoinInvitation(
        address: access.address,
        login: account,
        code: issued.code,
      ).encode();
    } on FormatException {
      if (context.mounted) {
        workflowError(
            context, StateError('Le code reçu ne peut pas former un QR.'));
      }
      return;
    }
    await workflowDetails(context, 'Code d’association', [
      Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 300),
          child: QsmCodeImage(
              value: payload,
              description: 'QR d’association au magasin QSM',
              square: true),
        ),
      ),
      SelectableText(issued.code,
          style: Theme.of(context).textTheme.headlineSmall),
      Text(
          'Pour $account. Valable jusqu’au ${_date(context, issued.expiresAt)}.'),
      const Text(
          'Sur le nouvel appareil, ouvre QSM et touche « Rejoindre un magasin par QR ».'),
      OutlinedButton.icon(
        onPressed: () => Clipboard.setData(ClipboardData(text: issued.code)),
        icon: const Icon(Icons.copy_outlined),
        label: const Text('Copier le code'),
      ),
    ]);
  }

  Future<void> _connect(BuildContext context, VoidCallback reload,
      {StoreDeviceLink? link}) async {
    final access =
        _ServerFields(address: link?.address ?? '', login: link?.login ?? '');
    var name = '', code = '';
    final saved = await workflowForm(
      context,
      link == null ? 'Associer cet appareil' : 'Vérifier l’adresse du magasin',
      [
        ...access.fields,
        if (link == null) ...[
          workflowText('Nom de l’appareil', (value) => name = value,
              required: true),
          workflowText('Code d’association', (value) => code = value,
              required: true),
        ],
      ],
      () => link == null
          ? repository.associate(access.value, name: name, code: code)
          : repository.verifyAddress(access.value),
      submitLabel: link == null ? 'Associer' : 'Vérifier et enregistrer',
    );
    if (saved && context.mounted) reload();
  }

  Future<void> _scan(BuildContext context, VoidCallback reload,
      StoreDeviceLink? current) async {
    var password = '';
    try {
      final scan = await BarcodeScanButton.scan(context);
      if (scan == null || !context.mounted) return;
      final invitation = MobileStoreInvitation.parse(scan);
      var name = current?.name ?? '';
      final saved = await workflowForm(
          context,
          'Associer au téléphone hôte',
          [
            Text(invitation.address),
            Text('Compte · ${invitation.login}'),
            workflowText('Nom de cet appareil', (value) => name = value,
                initial: name, required: true),
            storeServerPassword((value) => password = value),
          ],
          () => repository.associate((
                address: invitation.address,
                login: invitation.login,
                password: password
              ), name: name, code: invitation.code, invitation: invitation),
          permission: StoreDeviceRepository.permission,
          submitLabel: 'Associer');
      if (!saved || !context.mounted) return;
      final state = await repository.state();
      if (!context.mounted) return;
      if (state.position == null) {
        await _import(context, state.link!, reload,
            verify: state.stockDate != null, enteredPassword: password);
      } else {
        await StoreSyncRepository(repository.session, forCash: false)
            .synchronize(password: password);
      }
      if (context.mounted) reload();
    } catch (error) {
      if (context.mounted) workflowError(context, error);
    } finally {
      password = '';
    }
  }

  Future<void> _import(
      BuildContext context, StoreDeviceLink link, VoidCallback reload,
      {required bool verify, String? enteredPassword}) async {
    var password = enteredPassword ?? '';
    StoreStartingStock? snapshot;
    final loaded = enteredPassword != null ||
        await workflowForm(context, 'Préparer le stock de départ', [
          Text('Compte serveur ${link.login}'),
          storeServerPassword((value) => password = value),
        ], () async {
          snapshot = await repository.startingStock(password);
        }, submitLabel: 'Vérifier le stock de départ');
    if (enteredPassword != null)
      snapshot = await repository.startingStock(password);
    if (!loaded || !context.mounted || snapshot == null) return;
    final stock = snapshot!;
    final applied = await workflowForm(
        context,
        verify ? 'Vérifier le stock de départ' : 'Reprendre le stock de départ',
        [
          Text('Magasin ${link.storeName}'),
          Text(
              '${stock.productCount} article(s) · ${stock.locationCount} emplacement(s)'),
          Text('Solde du magasin au ${_date(context, stock.capturedAt)}'),
          Text(verify
              ? 'QSM compare les soldes de cet appareil au solde actuel du magasin avant d’ouvrir la synchronisation.'
              : 'Vérifie que tu as sauvegardé la base locale et choisi ce magasin comme référence. QSM signalera les écarts avec les articles et stocks déjà présents.'),
        ], () async {
      await repository.importStartingStock(stock);
      if (link.fingerprint != null) {
        await StoreSyncRepository(repository.session, forCash: false)
            .synchronize(password: password);
      }
    },
        submitLabel:
            verify ? 'Confirmer le rapprochement' : 'Confirmer la reprise');
    password = '';
    if (applied && context.mounted) reload();
  }

  String _date(BuildContext context, DateTime date) {
    final local = date.toLocal();
    final strings = MaterialLocalizations.of(context);
    return '${strings.formatShortDate(local)} à ${strings.formatTimeOfDay(TimeOfDay.fromDateTime(local))}';
  }

  String _role(String role) => switch (role) {
        'OWNER' => 'Propriétaire',
        'STOCK_KEEPER' => 'Magasinier',
        'CASHIER' => 'Caissier',
        _ => role,
      };
}

class _ServerFields {
  _ServerFields({this.address = '', this.login = ''});

  String address, login, password = '';
  StoreAccess get value => (address: address, login: login, password: password);

  List<Widget> get fields => [
        TextFormField(
          initialValue: address,
          decoration: const InputDecoration(labelText: 'Adresse du serveur'),
          keyboardType: TextInputType.url,
          autocorrect: false,
          validator: requiredText,
          onSaved: (value) => address = value!.trim(),
        ),
        workflowText('Identifiant serveur', (value) => login = value,
            initial: login, required: true),
        storeServerPassword((value) => password = value),
      ];
}
