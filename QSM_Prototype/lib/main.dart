import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'core/theme/qsm_theme.dart';
import 'data/app_database.dart';
import 'data/local_backup_repository.dart';
import 'data/security_repository.dart';
import 'screens/home_screen.dart';
import 'screens/sign_in_screen.dart';
import 'widgets/session_scope.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppDatabase.instance.initialize();
  runApp(const QsmApp());
}

class QsmApp extends StatefulWidget {
  const QsmApp({super.key, this.initialScreen});

  final Widget? initialScreen;

  @override
  State<QsmApp> createState() => _QsmAppState();
}

class _QsmAppState extends State<QsmApp> {
  late var _security = SecurityRepository(AppDatabase.instance.db);
  QsmSession? _session;
  Timer? _expiry;
  bool _restoring = false;
  String? _restoreNotice;

  void _signedIn(QsmSession session) {
    _expiry?.cancel();
    _expiry = Timer(session.expiresAt.difference(DateTime.now()), _signOut);
    setState(() {
      _session = session;
      _restoreNotice = null;
    });
  }

  Future<void> _signOut() async {
    _expiry?.cancel();
    final session = _session;
    setState(() => _session = null);
    if (session != null) await _security.logout(session);
  }

  Future<void> _restore(PreparedLocalBackup backup) async {
    var started = false;
    final database = AppDatabase.instance;
    try {
      final session = _session;
      if (session == null) throw StateError('Connectez-vous pour restaurer.');
      await session.check('backup.manage');
      if (!mounted || _session != session) {
        throw StateError('La session a expiré.');
      }
      started = true;
      _expiry?.cancel();
      setState(() {
        _session = null;
        _restoring = true;
        _restoreNotice = null;
      });
      await database.restore(backup);
      _restoreNotice =
          'Sauvegarde restaurée. Connectez-vous avec un compte de la base restaurée.';
      try {
        await database.db.transaction((txn) => appendAudit(txn,
            action: 'LOCAL_BACKUP_RESTORED', entity: 'backup', id: null));
      } catch (_) {
        _restoreNotice =
            'Sauvegarde restaurée. Le journal n’a pas pu enregistrer l’opération.';
      }
    } catch (_) {
      if (!started) rethrow;
      _restoreNotice =
          'La restauration a été interrompue. Une reconnexion est nécessaire.';
    } finally {
      try {
        await backup.discard();
      } on FileSystemException {
        _restoreNotice ??=
            'Le dossier temporaire de restauration doit être nettoyé.';
      }
      if (started && mounted) {
        if (database.isOpen) _security = SecurityRepository(database.db);
        setState(() => _restoring = false);
      }
    }
  }

  @override
  void dispose() {
    _expiry?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    final app = MaterialApp(
      key: ValueKey((session, _restoring)),
      title: 'QSM - Quincaillerie Stock Manager',
      debugShowCheckedModeBanner: false,
      theme: QsmTheme.light,
      locale: const Locale('fr', 'BF'),
      supportedLocales: const [Locale('fr', 'BF'), Locale('fr')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: widget.initialScreen ??
          (_restoring
              ? const Scaffold(
                  body: Center(child: Text('Restauration de la sauvegarde…')))
              : !AppDatabase.instance.isOpen
                  ? const Scaffold(
                      body: Center(
                          child: Text('Base indisponible. Relancez QSM.')))
                  : session == null
                      ? SignInScreen(
                          security: _security,
                          onLogin: _signedIn,
                          notice: _restoreNotice,
                        )
                      : HomeScreen(
                          onSignOut: _signOut,
                          onRestoreBackup: _restore,
                        )),
    );
    return session == null ? app : SessionScope(session: session, child: app);
  }
}
