import 'dart:io';

import 'package:flutter/material.dart';

import '../core/network/qsm_api_client.dart';
import '../data/online_sales_repository.dart';
import '../widgets/workflow_widgets.dart';

class OnlineStockScreen extends StatefulWidget {
  const OnlineStockScreen({super.key, required this.repository});

  final OnlineSalesRepository repository;

  @override
  State<OnlineStockScreen> createState() => _OnlineStockScreenState();
}

class _OnlineStockScreenState extends State<OnlineStockScreen> {
  final _search = TextEditingController();
  List<OnlineStockLocation> _locations = [];
  List<OnlineStockRow> _items = [];
  String? _locationId;
  String _loadedQuery = '';
  PendingStockReceipt? _pending;
  bool _busy = false;
  bool _hasMore = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on QsmApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on FileSystemException {
      if (mounted) {
        setState(() =>
            _error = 'Impossible de conserver la réception sur cet appareil.');
      }
    } on FormatException {
      if (mounted)
        setState(() => _error = 'Les données du stock sont illisibles.');
    } on TypeError {
      if (mounted)
        setState(() => _error = 'La réponse du stock est incompatible.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _fetch({bool append = false}) async {
    final query = append ? _loadedQuery : _search.text.trim();
    final result = await widget.repository.stockLevels(
      locationId: _locationId,
      query: query,
      offset: append ? _items.length : 0,
    );
    if (!mounted) return;
    setState(() {
      _loadedQuery = query;
      _locations = result.locations;
      _items = append ? [..._items, ...result.items] : result.items;
      _hasMore = result.hasMore;
    });
  }

  Future<void> _refresh() => _run(() async {
        if (widget.repository.canReceive) {
          final attempt = await widget.repository.pendingStockReceipt();
          if (!mounted) return;
          setState(() => _pending = attempt);
        }
        await _fetch();
      });

  Future<void> _receive(OnlineStockRow row) async {
    String quantity = '', reason = '';
    final saved = await workflowForm(
      context,
      'Réceptionner ${row.sku}',
      [
        Text('${row.name} · ${row.locationName}'),
        TextFormField(
          decoration: InputDecoration(labelText: 'Quantité (${row.unit})'),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          validator: (value) {
            final entered = (value ?? '').trim();
            if (!RegExp(r'^[0-9]{1,12}([,.][0-9]{1,6})?$').hasMatch(entered) ||
                !RegExp(r'[1-9]').hasMatch(entered)) {
              return 'Saisis une quantité positive.';
            }
            return null;
          },
          onSaved: (value) => quantity = value!.trim().replaceAll(',', '.'),
        ),
        workflowText('Motif ou référence du bon', (value) => reason = value,
            required: true),
      ],
      () async {
        if (reason.length > 240) throw ArgumentError('Le motif est trop long.');
      },
      submitLabel: 'Valider la réception',
    );
    if (!mounted || !saved) return;
    await _run(() async {
      final attempt = await widget.repository.saveStockReceipt(
        row,
        quantity: quantity,
        reason: reason,
      );
      if (mounted) setState(() => _pending = attempt);
      await _confirm(attempt);
    });
  }

  Future<void> _confirm(PendingStockReceipt attempt) async {
    try {
      await widget.repository.confirmStockReceipt(attempt);
    } finally {
      if (mounted) {
        final pending = await widget.repository.pendingStockReceipt();
        if (mounted) setState(() => _pending = pending);
      }
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Réception enregistrée.')),
    );
    await _fetch();
  }

  String _displayQuantity(String value) {
    if (!value.contains('.')) return value;
    return value
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst(RegExp(r'\.$'), '')
        .replaceAll('.', ',');
  }

  @override
  Widget build(BuildContext context) {
    final pending = _pending;
    final error = _error;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Stocks'),
        actions: [
          IconButton(
            tooltip: 'Actualiser le stock',
            onPressed: _busy ? null : _refresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: RefreshIndicator(
            onRefresh: _refresh,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(16),
              children: [
                TextField(
                  controller: _search,
                  enabled: !_busy,
                  maxLength: 160,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => _refresh(),
                  decoration: InputDecoration(
                    labelText: 'Nom, référence ou code-barres',
                    counterText: '',
                    suffixIcon: IconButton(
                      tooltip: 'Rechercher dans le stock',
                      onPressed: _busy ? null : _refresh,
                      icon: const Icon(Icons.search),
                    ),
                  ),
                ),
                if (_locations.length > 1) ...[
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: _locationId ?? '',
                    decoration: const InputDecoration(labelText: 'Emplacement'),
                    items: [
                      const DropdownMenuItem(
                          value: '', child: Text('Tous les emplacements')),
                      for (final location in _locations)
                        DropdownMenuItem(
                            value: location.id, child: Text(location.name)),
                    ],
                    onChanged: _busy
                        ? null
                        : (value) {
                            setState(() {
                              _locationId = value == '' ? null : value;
                              _items = [];
                              _hasMore = false;
                            });
                            _refresh();
                          },
                  ),
                ],
                const SizedBox(height: 12),
                if (_busy) const LinearProgressIndicator(),
                if (error != null)
                  Text(error,
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.error)),
                if (pending != null)
                  FilledButton.icon(
                    onPressed:
                        _busy ? null : () => _run(() => _confirm(pending)),
                    icon: const Icon(Icons.refresh),
                    label: const Text('Vérifier la réception en attente'),
                  ),
                if (!_busy && error == null && _items.isEmpty)
                  const Text('Aucun article trouvé.'),
                for (final row in _items)
                  Card(
                    child: ListTile(
                      title: Text(row.name),
                      subtitle: Text('${row.sku} · ${row.locationName}'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(_displayQuantity(row.quantity),
                                  style:
                                      Theme.of(context).textTheme.titleMedium),
                              Text(row.unit),
                            ],
                          ),
                          if (widget.repository.canReceive)
                            IconButton(
                              tooltip: 'Réceptionner ${row.sku}',
                              onPressed: _busy || pending != null
                                  ? null
                                  : () => _receive(row),
                              icon: const Icon(Icons.add_circle_outline),
                            ),
                        ],
                      ),
                    ),
                  ),
                if (_hasMore && error == null)
                  OutlinedButton(
                    onPressed:
                        _busy ? null : () => _run(() => _fetch(append: true)),
                    child: const Text('Afficher la suite'),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
