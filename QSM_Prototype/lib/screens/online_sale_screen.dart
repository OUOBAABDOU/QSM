import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../core/format/qsm_money_formatter.dart';
import '../core/network/qsm_api_client.dart';
import '../core/network/server_invitation.dart';
import '../data/app_database.dart';
import '../data/currency_settings.dart';
import '../data/online_sales_repository.dart';
import '../widgets/barcode_scan_button.dart';
import '../widgets/password_field.dart';
import '../widgets/workflow_widgets.dart';
import 'online_stock_screen.dart';

class OnlineSaleScreen extends StatefulWidget {
  const OnlineSaleScreen({super.key, required this.apiUrl});

  final String apiUrl;

  @override
  State<OnlineSaleScreen> createState() => _OnlineSaleScreenState();
}

class _OnlineSaleScreenState extends State<OnlineSaleScreen> {
  final _login = TextEditingController();
  final _password = TextEditingController();
  final _code = TextEditingController();
  final _codeFocus = FocusNode();
  final _basket = <String, ({OnlineProduct product, int quantity})>{};
  OnlineSalesRepository? _repository;
  String? _operator;
  OnlineCash? _cash;
  PendingOnlineSale? _pending;
  OnlineReceipt? _receipt;
  String? _error;
  String _currencyCode = 'XOF';
  bool _busy = true;

  @override
  void initState() {
    super.initState();
    try {
      _useServer(QsmApiClient(widget.apiUrl));
    } on QsmApiException catch (error) {
      _error = error.message;
    }
    _loadCurrency();
    _restoreServer();
  }

  Future<void> _loadCurrency() async {
    try {
      final code = await configuredCurrencyCode(AppDatabase.instance.db);
      if (mounted) setState(() => _currencyCode = code);
    } catch (_) {
      // Keep the standard currency when the local setting is unavailable.
    }
  }

  Future<File> _serverSettings() async {
    final directory = await getApplicationSupportDirectory();
    return File(
      '${directory.path}${Platform.pathSeparator}qsm-pilot-server.txt',
    );
  }

  void _useServer(QsmApiClient client) {
    _repository?.close();
    _repository = OnlineSalesRepository(client);
    _error = null;
  }

  Future<void> _restoreServer() async {
    try {
      final file = await _serverSettings();
      if (await file.exists()) {
        final address = await file.readAsString();
        if (mounted) _useServer(QsmApiClient(address));
      }
    } on FileSystemException {
      _error = 'Impossible de lire l’adresse enregistrée sur cet appareil.';
    } on MissingPlatformDirectoryException {
      _error = 'Impossible de lire l’adresse enregistrée sur cet appareil.';
    } on QsmApiException catch (error) {
      _error = error.message;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _editServer() async {
    var address = _repository?.api.baseUri.origin ?? widget.apiUrl;
    await workflowForm(
      context,
      'Serveur QSM',
      [
        TextFormField(
          initialValue: address,
          decoration: const InputDecoration(
            labelText: 'Adresse du serveur',
            hintText: 'http://192.168.137.1:8000',
          ),
          keyboardType: TextInputType.url,
          autocorrect: false,
          enableSuggestions: false,
          onSaved: (value) => address = value ?? '',
        ),
      ],
      () async {
        final client = QsmApiClient(address);
        try {
          final file = await _serverSettings();
          await file.parent.create(recursive: true);
          final staged = File('${file.path}.tmp');
          await staged.writeAsString(client.baseUri.origin, flush: true);
          await staged.rename(file.path);
        } catch (_) {
          client.close();
          throw const QsmApiException(
            'SERVER_SETTINGS',
            'Impossible d’enregistrer l’adresse sur cet appareil.',
          );
        }
        if (mounted) {
          setState(() => _useServer(client));
        } else {
          client.close();
        }
      },
    );
  }

  @override
  void dispose() {
    _login.dispose();
    _password.dispose();
    _code.dispose();
    _codeFocus.dispose();
    _repository?.close();
    super.dispose();
  }

  Future<void> _run(
    Future<void> Function(OnlineSalesRepository repository) action,
  ) async {
    final repository = _repository;
    if (_busy || repository == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action(repository);
    } on QsmApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on FileSystemException {
      if (mounted) {
        setState(
          () => _error =
              'Impossible de lire ou conserver la vente en attente sur cet appareil.',
        );
      }
    } on FormatException {
      if (mounted) {
        setState(() => _error = 'Les données de la vente sont illisibles.');
      }
    } on TypeError {
      if (mounted) {
        setState(
          () => _error =
              'Les données du serveur sont incompatibles avec ce pilote.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _join() async {
    if (_busy) return;
    try {
      final scan = await BarcodeScanButton.scan(context);
      if (scan == null || !mounted) return;
      final invitation = ServerJoinInvitation.parse(scan);
      final current = _repository;
      if (current == null || current.api.baseUri.origin != invitation.address) {
        final previous = current;
        _useServer(QsmApiClient(invitation.address));
        previous?.close();
      }
      await _run((repository) async {
        final operator = await repository.signInPairing(invitation.code);
        if (!mounted) return;
        setState(() => _operator = operator);
        if (repository.canSell) await _load(repository);
      });
    } on FormatException {
      if (mounted) {
        setState(
          () =>
              _error = 'Scanne un QR d’invitation affiché par le serveur QSM.',
        );
      }
    } on QsmApiException {
      // _run affiche déjà le message du serveur.
    }
  }

  Future<void> _load(OnlineSalesRepository repository) async {
    final pending = await repository.pendingSale();
    if (!mounted) return;
    setState(() => _pending = pending);
    final cash = await repository.cash();
    if (mounted) setState(() => _cash = cash);
  }

  Future<void> _checkServer() => _run((repository) async {
        final status = await repository.api.send('GET', '/health');
        if (status is! Map || status['status'] != 'ok') {
          throw const QsmApiException(
            'SERVER_HEALTH',
            'Cette adresse ne renvoie pas l’état du serveur QSM.',
          );
        }
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Le serveur QSM répond.')),
          );
        }
      });

  Future<void> _signIn() => _run((repository) async {
        if (_login.text.trim().isEmpty || _password.text.isEmpty) {
          throw const QsmApiException(
            'LOGIN_REQUIRED',
            'Saisis ton identifiant et ton mot de passe.',
          );
        }
        final operator = await repository.signIn(_login.text, _password.text);
        if (!mounted) return;
        _password.clear();
        setState(() => _operator = operator);
        if (repository.canSell) await _load(repository);
      });

  void _openStock() {
    final repository = _repository;
    if (repository == null) return;
    Navigator.of(context).push<void>(
      MaterialPageRoute(
          builder: (_) => OnlineStockScreen(repository: repository)),
    );
  }

  Future<void> _signOut() => _run((repository) async {
        try {
          await repository.signOut();
        } finally {
          if (mounted) {
            setState(() {
              _operator = null;
              _cash = null;
              _pending = null;
              _receipt = null;
              _basket.clear();
            });
          }
        }
      });

  Future<void> _openCash(OnlineCash cash) => _run((repository) async {
        var opening = 0;
        final accepted = await workflowForm(
          context,
          'Ouvrir la caisse',
          [
            workflowMoney(
              'Fond de caisse ($_currencyCode)',
              (value) => opening = value,
              initial: 0,
            ),
          ],
          () async {},
          submitLabel: 'Ouvrir',
        );
        if (!accepted || !mounted) return;
        final opened = await repository.openCash(cash, opening);
        if (mounted) setState(() => _cash = opened);
      });

  Future<void> _addCode(String text) async {
    final code = text.trim();
    if (code.isEmpty || _pending != null) return;
    await _run((repository) async {
      final product = await repository.product(code);
      if (!mounted) return;
      _code.clear();
      setState(() {
        _receipt = null;
        final count = _basket[product.code]?.quantity ?? 0;
        _basket[product.code] = (product: product, quantity: count + 1);
      });
    });
    if (mounted) _codeFocus.requestFocus();
  }

  Future<void> _checkout(String sessionId) => _run((repository) async {
        final draft = await repository.prepareSale(sessionId, _basket.values);
        if (!mounted) return;
        var received = draft.totalMinor;
        final accepted = await workflowForm(
          context,
          'Encaisser en espèces',
          [
            Text('Total à payer  ${_fcfa(draft.totalMinor)}'),
            workflowMoney(
              'Espèces reçues ($_currencyCode)',
              (value) => received = value,
              initial: draft.totalMinor,
              positive: true,
            ),
          ],
          () async {
            if (received < draft.totalMinor) {
              throw ArgumentError(
                  'Les espèces reçues sont inférieures au total.');
            }
          },
          submitLabel: 'Valider la vente',
        );
        if (!accepted || !mounted) return;
        final attempt = await repository.saveConfirmation(draft, received);
        if (!mounted) return;
        setState(() => _pending = attempt);
        await _confirm(repository, attempt);
      });

  Future<void> _confirm(
    OnlineSalesRepository repository,
    PendingOnlineSale attempt,
  ) async {
    try {
      final receipt = await repository.confirm(attempt);
      if (!mounted) return;
      setState(() {
        _receipt = receipt;
        _pending = null;
        _basket.clear();
      });
    } on QsmApiException catch (error) {
      const rejected = {
        'INSUFFICIENT_STOCK',
        'PAYMENT_INSUFFICIENT',
        'EMPTY_SALE',
        'SALE_VERSION_CHANGED',
        'CASH_SESSION_CLOSED',
      };
      if (rejected.contains(error.code)) {
        await repository.discardPending();
        if (mounted) {
          setState(() {
            _pending = null;
            if (error.code == 'CASH_SESSION_CLOSED') _cash = null;
          });
        }
      }
      rethrow;
    }
  }

  String _fcfa(int amount) => QsmMoneyFormatter.formatMinor(
        amount,
        currencyCode: _currencyCode,
      );

  int? get _estimate {
    const maximum = 9000000000000000;
    var total = 0;
    for (final line in _basket.values) {
      final price = line.product.unitPriceMinor;
      if (price > 0 && line.quantity > (maximum - total) ~/ price) return null;
      total += price * line.quantity;
    }
    return total;
  }

  @override
  Widget build(BuildContext context) {
    final cash = _cash;
    final sessionId = cash?.sessionId;
    final attempt = _pending;
    final cashRole = _repository?.canSell ?? false;
    final canSell = !_busy && attempt == null && sessionId != null;
    final total = _estimate;
    return Scaffold(
      appBar: AppBar(
        title: const Text('QSM connecté · Pilote'),
        actions: [
          if (_operator != null)
            IconButton(
              onPressed: _busy ? null : _signOut,
              tooltip: 'Déconnexion',
              icon: const Icon(Icons.logout),
            ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              if (_busy) const LinearProgressIndicator(),
              if (_error case final error?)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    error,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              if (_operator == null) ...[
                OutlinedButton.icon(
                  onPressed: _busy ? null : _editServer,
                  icon: const Icon(Icons.settings_ethernet),
                  label: const Text('Adresse du serveur'),
                ),
                Text(_repository?.api.baseUri.origin ?? widget.apiUrl),
                TextButton(
                  onPressed: _busy || _repository == null ? null : _checkServer,
                  child: const Text('Tester la connexion'),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _login,
                  enabled: !_busy,
                  decoration: const InputDecoration(
                    labelText: 'Identifiant serveur',
                  ),
                  textInputAction: TextInputAction.next,
                ),
                const SizedBox(height: 12),
                QsmPasswordField(
                  controller: _password,
                  enabled: !_busy,
                  labelText: 'Mot de passe',
                  onFieldSubmitted: (_) => _signIn(),
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: _busy || _repository == null ? null : _signIn,
                  child: const Text('Se connecter'),
                ),
                if (BarcodeScanButton.isSupported)
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _join,
                    icon: const Icon(Icons.qr_code_scanner),
                    label: const Text('Rejoindre par QR'),
                  ),
              ] else ...[
                Text(_operator!, style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _openStock,
                  icon: const Icon(Icons.inventory_2_outlined),
                  label: const Text('Stocks'),
                ),
                if (cashRole) ...[
                  if (_receipt case final receipt?)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Vente confirmée'),
                            SelectableText(receipt.id),
                            Text('Total  ${_fcfa(receipt.totalMinor)}'),
                            Text(
                              'Monnaie à rendre  ${_fcfa(receipt.changeMinor)}',
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (attempt != null)
                    FilledButton(
                      onPressed: _busy
                          ? null
                          : () => _run((repo) => _confirm(repo, attempt)),
                      child: const Text('Vérifier la vente en attente'),
                    )
                  else if (cash == null)
                    OutlinedButton(
                      onPressed: _busy ? null : () => _run(_load),
                      child: const Text('Recharger la caisse'),
                    )
                  else if (sessionId == null)
                    FilledButton(
                      onPressed: _busy ? null : () => _openCash(cash),
                      child: const Text('Ouvrir la caisse'),
                    )
                  else ...[
                    Text('${cash.name} ouverte'),
                    const SizedBox(height: 16),
                    TextField(
                      controller: _code,
                      focusNode: _codeFocus,
                      enabled: canSell,
                      onSubmitted: _addCode,
                      decoration: InputDecoration(
                        labelText: 'Code-barres',
                        suffixIcon: BarcodeScanButton.isSupported
                            ? BarcodeScanButton(
                                onScanned: canSell ? _addCode : null,
                              )
                            : IconButton(
                                onPressed:
                                    canSell ? () => _addCode(_code.text) : null,
                                tooltip: 'Ajouter le code',
                                icon: const Icon(Icons.add),
                              ),
                      ),
                    ),
                    if (BarcodeScanButton.isSupported)
                      TextButton(
                        onPressed: canSell ? () => _addCode(_code.text) : null,
                        child: const Text('Ajouter le code'),
                      ),
                    for (final line in _basket.values)
                      ListTile(
                        title: Text(line.product.name),
                        subtitle: Text(
                          '${line.quantity} × ${_fcfa(line.product.unitPriceMinor)} par ${line.product.unit}',
                        ),
                        trailing: IconButton(
                          tooltip: 'Enlever une unité',
                          icon: const Icon(Icons.remove_circle_outline),
                          onPressed: canSell
                              ? () => setState(() {
                                    final code = line.product.code;
                                    if (line.quantity == 1) {
                                      _basket.remove(code);
                                    } else {
                                      _basket[code] = (
                                        product: line.product,
                                        quantity: line.quantity - 1,
                                      );
                                    }
                                  })
                              : null,
                        ),
                      ),
                    Text(
                      total == null
                          ? 'Montant trop élevé'
                          : 'Total  ${_fcfa(total)}',
                    ),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: canSell && total != null && total > 0
                          ? () => _checkout(sessionId)
                          : null,
                      icon: const Icon(Icons.payments_outlined),
                      label: const Text('Encaisser'),
                    ),
                  ],
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }
}
