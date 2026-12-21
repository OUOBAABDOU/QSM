import 'dart:io';

import 'package:flutter/material.dart';

import '../core/network/mobile_store_invitation.dart';
import '../data/mobile_store_protocol.dart';
import '../data/security_repository.dart';
import '../data/store_join.dart';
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
  String? _error;

  @override
  void dispose() {
    _username.dispose();
    _name.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit(bool setup) async {
    if (_waiting || !_form.currentState!.validate()) return;
    final username = _username.text.trim();
    final password = _password.text;
    setState(() {
      _waiting = true;
      _error = null;
    });
    try {
      if (setup)
        await widget.security.createOwner(
            username: username, displayName: _name.text, password: password);
      final session = await widget.security
          .login(username, password, platform: Platform.operatingSystem);
      if (!mounted) return;
      _password.clear();
      if (session == null)
        throw StateError(
            'Identifiants invalides ou accès temporairement verrouillé.');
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
                                  'assets/branding/qsm_logo.png',
                                  width: 128,
                                  height: 120,
                                  fit: BoxFit.contain,
                                  semanticLabel:
                                      'QSM, Quincaillerie Stock Manager',
                                ),
                                Text('Version 1.13.0',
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
                                    : 'Connexion à QSM',
                                style: Theme.of(context).textTheme.titleLarge),
                            if (setup)
                              const Text(
                                  'Choisis ton identifiant et un mot de passe d’au moins 10 caractères.'),
                            TextFormField(
                                controller: _username,
                                validator: requiredText,
                                enabled: !_waiting,
                                decoration: const InputDecoration(
                                    labelText: 'Identifiant')),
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
                          ],
                        )),
                  ))),
            );
          },
        )),
      );
}
