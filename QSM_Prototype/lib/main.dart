import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:sqflite/sqflite.dart';
import 'core/network/qsm_api_client.dart';
import 'core/theme/qsm_theme.dart';
import 'data/app_database.dart';
import 'data/local_backup_repository.dart';
import 'data/mobile_store_host.dart';
import 'data/security_repository.dart';
import 'data/store_sync_repository.dart';
import 'screens/home_screen.dart';
import 'screens/online_sale_screen.dart';
import 'screens/sign_in_screen.dart';
import 'widgets/session_scope.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const apiUrl = String.fromEnvironment('QSM_API_URL');
  if (apiUrl.isNotEmpty) {
    runApp(const QsmApp(initialScreen: OnlineSaleScreen(apiUrl: apiUrl)));
    return;
  }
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
  Timer? _syncTimer;
  late final AppLifecycleListener _lifecycle;
  bool _restoring = false;
  String? _restoreNotice;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: () {
      if (_session case final session?) unawaited(_resumeStoreSync(session));
    });
  }

  void _signedIn(QsmSession session) {
    _expiry?.cancel();
    _expiry = Timer(session.expiresAt.difference(DateTime.now()), _signOut);
    setState(() {
      _session = session;
      _restoreNotice = null;
    });
    _syncTimer?.cancel();
    _syncTimer = Timer.periodic(const Duration(seconds: 15),
        (_) => unawaited(_resumeStoreSync(session)));
    unawaited(_resumeStoreSync(session));
  }

  Future<void> _resumeStoreSync(QsmSession session) async {
    if (!mounted ||
        _session != session ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    final forCash = !session.can('stock.read');
    if (forCash && !session.can('cash.manage')) return;
    try {
      await StoreSyncRepository(session, forCash: forCash)
          .synchronize(automatic: true);
    } on QsmApiException {
      // A later attempt uses the same durable queue and authenticated device.
    } on StateError {
      // The local account may have expired or signed out during an attempt.
    } on DatabaseException {
      if (!mounted || _session != session || _restoring) return;
      rethrow;
    } on PlatformException {
      // A credential can be reactivated manually if storage is unavailable.
    } on FileSystemException {
      // Keep the queue in SQLite if the credential file cannot be accessed.
    }
  }

  Future<void> _signOut() async {
    _expiry?.cancel();
    _syncTimer?.cancel();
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
      _syncTimer?.cancel();
      setState(() {
        _session = null;
        _restoring = true;
        _restoreNotice = null;
      });
      await MobileStoreHost.instance.stop();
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
    _syncTimer?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    final app = MaterialApp(
      key: ValueKey((session, _restoring)),
      title: 'Logiciel de gestion de stock',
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
                          child: Text(
                              'Base indisponible. Relancez le logiciel de gestion de stock.')))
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
