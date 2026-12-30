import 'dart:io';

import 'package:flutter/material.dart';

import '../core/network/mobile_store_invitation.dart';
import '../data/mobile_store_protocol.dart';
import '../data/experience_repository.dart';
import 'activity_configuration_screen.dart';
import 'activity_profile_selection_screen.dart';
import '../data/security_repository.dart';
import '../data/store_join.dart';
import 'privacy_rules_screen.dart';
import '../widgets/barcode_scan_button.dart';
import '../widgets/password_field.dart';
import '../widgets/save_dialog.dart';
import '../widgets/workflow_widgets.dart';

class SignInScreen extends StatefulWidget {
  const SignInScreen(
      {super.key, required this.security, required this.onLogin, this.notice});

  final SecurityRepository security;
  final ValueChanged<QsmSession> onLogin;
  final String? notice;

  @override
  State<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<SignInScreen> {
  late final _setup = widget.security.setupRequired();
  final _form = GlobalKey<FormState>();
  final _username = TextEditingController();
  final _name = TextEditingController();
  final _password = TextEditingController();
  bool _waiting = false;
  bool _rememberedLoaded = false;
  bool _changeAccount = false;
  List<LoginAccount> _availableAccounts = const [];
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadRememberedUsername();
  }

  Future<void> _loadRememberedUsername() async {
    try {
      final (username, accounts) = await (
        widget.security.rememberedUsername(),
        widget.security.activeAccounts(),
      ).wait;
      if (!mounted) return;
      setState(() {
        _availableAccounts = accounts;
        _rememberedLoaded = true;
        final rememberedIsActive = accounts.any((a) => a.username == username);
        final selected = rememberedIsActive
            ? username
            : accounts.length == 1
                ? accounts.single.username
                : null;
        if (selected != null) _username.text = selected;
      });
    } catch (_) {
      if (mounted) setState(() => _rememberedLoaded = true);
    }
  }

  @override
  void dispose() {
    _username.dispose();
    _name.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit(bool setup) async {
    if (_waiting || !_form.currentState!.validate()) return;
    var username = _username.text.trim();
    if (!setup && username.isEmpty) {
      setState(() => _error = 'Choisis un compte pour continuer.');
      return;
    }
    final password = _password.text;
    setState(() {
      _waiting = true;
      _error = null;
    });
    try {
      if (setup) {
        username = await widget.security
            .createOwner(displayName: _name.text, password: password);
      }
      final session = await widget.security
          .login(username, password, platform: Platform.operatingSystem);
      if (!mounted) return;
      _password.clear();
      if (session == null)
        throw StateError(
            'Identifiants invalides ou accès temporairement verrouillé.');
      try {
        await widget.security.rememberUsername(username);
      } catch (_) {
        // Sign-in remains available if saving this convenience setting fails.
      }
      if (setup) {
        await ExperienceRepository(session).initialize(
          businessName: _name.text.trim(),
          currency: 'XOF',
          profile: const InstallationProfile(),
        );
      }
      final pendingConfiguration = session.can('settings.manage') &&
          (await session.repository.db.query('qsm_settings',
                  columns: ['key'],
                  where: 'key = ?',
                  whereArgs: ['activity_configuration_pending']))
              .isNotEmpty;
      if (setup || pendingConfiguration) {
        if (setup) {
          final selectedProfile = await Navigator.of(context).push<ActivityProfile>(
            MaterialPageRoute(
              builder: (_) => ActivityProfileSelectionScreen(
                session: session,
                onProfileSelected: (profile) {
                  Navigator.pop(context, profile);
                },
              ),
            ),
          );
          if (selectedProfile == null) {
            throw StateError('Sélectionne une activité pour continuer.');
          }
          await ExperienceRepository(session).saveProfile(
            InstallationProfile(activity: selectedProfile),
          );
        }
        final configured = await Navigator.of(context).push<bool>(
          MaterialPageRoute(
            builder: (_) => ActivityConfigurationScreen(
              session: session,
              setup: true,
            ),
          ),
        );
        if (configured != true) {
          throw StateError(
              'Valide la configuration de ton activité pour continuer.');
        }
      }
      if (!mounted) return;
      widget.onLogin(session);
    } catch (failure) {
      if (!mounted) return;
      _password.clear();
      setState(() {
        _waiting = false;
        _error = failure is StateError
            ? failure.message
            : failure is ArgumentError
                ? failure.message.toString()
                : 'La connexion n’a pas abouti.';
      });
    }
  }

  Future<void> _join() async {
    if (_waiting) return;
    try {
      final scan = await BarcodeScanButton.scan(context);
      if (scan == null || !mounted) return;
      final invitation = MobileStoreInvitation.parse(scan);
      var name = '';
      final accepted = await workflowForm(
          context,
          'Rejoindre le magasin',
          [
            Text(invitation.address),
            Text('Compte · ${invitation.login}'),
            workflowText('Nom de cet appareil', (value) => name = value,
                required: true),
          ],
          () async {},
          submitLabel: 'Rejoindre');
      if (!accepted || !mounted) return;
      setState(() {
        _waiting = true;
        _error = null;
      });
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => const AlertDialog(
          content: Row(
            children: [
              CircularProgressIndicator(),
              SizedBox(width: 16),
              Expanded(
                child: Text('En attente de validation par le propriétaire…'),
              ),
            ],
          ),
        ),
      );
      final QsmSession session;
      try {
        session = await joinStoreByInvitation(invitation,
            deviceName: name, platform: Platform.operatingSystem);
      } finally {
        if (mounted) Navigator.of(context).pop();
      }
      if (!mounted) return;
      widget.onLogin(session);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _waiting = false;
        _error = error is StateError
            ? error.message
            : error is MobileStoreError
                ? error.message
                : 'La connexion au magasin n’a pas abouti.';
      });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
            child: FutureBuilder<bool>(
          future: _setup,
          builder: (context, snapshot) {
            if (snapshot.hasError)
              return const Text('Impossible de charger les comptes QSM.');
            if (!snapshot.hasData) return const CircularProgressIndicator();
            final setup = snapshot.requireData;
            final selectedAccount = _availableAccounts
                .where((account) => account.username == _username.text)
                .firstOrNull;
            return SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: SizedBox(
                  width: 440,
                  child: Card(
                      child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Form(
                        key: _form,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: 14,
                          children: [
                            Column(
                              mainAxisSize: MainAxisSize.min,
                              spacing: 6,
                              children: [
                                Image.asset(
                                  'assets/branding/qsm_symbol.png',
                                  width: 96,
                                  height: 92,
                                  fit: BoxFit.contain,
                                  semanticLabel: 'Logiciel de gestion de stock',
                                ),
                                const Text('Logiciel de gestion de stock'),
                                Text('Version 1.14.0',
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelMedium),
                              ],
                            ),
                            if (widget.notice case final String notice)
                              Text(notice),
                            Text(
                                setup
                                    ? 'Créer le compte propriétaire'
                                    : 'Connexion au logiciel',
                                style: Theme.of(context).textTheme.titleLarge),
                            if (setup)
                              const Text(
                                  'Saisis ton nom et choisis un mot de passe d’au moins 10 caractères.'),
                            if (!setup && !_rememberedLoaded)
                              const LinearProgressIndicator()
                            else if (!setup && _availableAccounts.isEmpty)
                              const Text('Aucun compte actif sur cet appareil.')
                            else if (!setup &&
                                _availableAccounts.length > 1 &&
                                (_changeAccount || _username.text.isEmpty))
                              DropdownButtonFormField<String>(
                                key: ValueKey(_username.text),
                                initialValue: _username.text.isEmpty
                                    ? null
                                    : _username.text,
                                validator: requiredText,
                                decoration: const InputDecoration(
                                    labelText: 'Choisir un compte'),
                                items: [
                                  for (final account in _availableAccounts)
                                    DropdownMenuItem(
                                      value: account.username,
                                      child: Text(
                                          '${account.displayName} · ${account.roleLabel}',
                                          overflow: TextOverflow.ellipsis),
                                    ),
                                ],
                                onChanged: _waiting
                                    ? null
                                    : (value) => setState(() {
                                          _username.text = value ?? '';
                                          _changeAccount = false;
                                        }),
                              )
                            else
                              Card(
                                child: ListTile(
                                  leading: const Icon(Icons.person_outline),
                                  title: Text(selectedAccount?.displayName ??
                                      'Compte sélectionné'),
                                  subtitle: Text(
                                      selectedAccount?.roleLabel ?? 'Compte'),
                                  trailing: _availableAccounts.length > 1
                                      ? TextButton(
                                          onPressed: _waiting
                                              ? null
                                              : () => setState(() {
                                                    _changeAccount = true;
                                                    _username.clear();
                                                  }),
                                          child: const Text('Changer'),
                                        )
                                      : null,
                                ),
                              ),
                            if (setup)
                              TextFormField(
                                  controller: _name,
                                  validator: requiredText,
                                  enabled: !_waiting,
                                  decoration: const InputDecoration(
                                      labelText: 'Nom du propriétaire')),
                            QsmPasswordField(
                                controller: _password,
                                validator: requiredText,
                                enabled: !_waiting,
                                labelText: 'Mot de passe',
                                onFieldSubmitted: (_) => _submit(setup)),
                            if (setup)
                              QsmPasswordField(
                                  validator: (value) => value != _password.text
                                      ? 'Les mots de passe doivent correspondre'
                                      : requiredText(value),
                                  enabled: !_waiting,
                                  labelText: 'Confirmer le mot de passe'),
                            if (_error != null)
                              Text(_error!,
                                  style: TextStyle(
                                      color:
                                          Theme.of(context).colorScheme.error)),
                            FilledButton(
                                onPressed:
                                    _waiting ? null : () => _submit(setup),
                                child: Text(setup
                                    ? 'Créer mon compte'
                                    : 'Se connecter')),
                            if (BarcodeScanButton.isSupported)
                              OutlinedButton.icon(
                                  onPressed: _waiting ? null : _join,
                                  icon: const Icon(Icons.qr_code_scanner),
                                  label: const Text(
                                      'Rejoindre un magasin par QR')),
                            TextButton.icon(
                              onPressed: _waiting
                                  ? null
                                  : () => Navigator.of(context).push(
                                        MaterialPageRoute<void>(
                                          builder: (_) =>
                                              const PrivacyRulesScreen(),
                                        ),
                                      ),
                              icon: const Icon(Icons.privacy_tip_outlined),
                              label: const Text(
                                  'Confidentialité et règles d’usage'),
                            ),
                          ],
                        )),
                  ))),
            );
          },
        )),
      );
}
