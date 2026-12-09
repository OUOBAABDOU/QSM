import 'dart:async';

import 'package:flutter/material.dart';
import 'data/app_database.dart';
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
  late final _security = SecurityRepository(AppDatabase.instance.db);
  QsmSession? _session;
  Timer? _expiry;

  void _signedIn(QsmSession session) {
    _expiry?.cancel();
    _expiry = Timer(session.expiresAt.difference(DateTime.now()), _signOut);
    setState(() => _session = session);
  }

  Future<void> _signOut() async {
    _expiry?.cancel();
    final session = _session;
    setState(() => _session = null);
    if (session != null) await _security.logout(session);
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
      key: ValueKey(session),
      title: 'QSM - Quincaillerie Stock Manager',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF174A72)),
        scaffoldBackgroundColor: const Color(0xFFF5F7FA),
        appBarTheme: const AppBarTheme(centerTitle: false),
        inputDecorationTheme: const InputDecorationTheme(
          border: OutlineInputBorder(),
          filled: true,
          fillColor: Colors.white,
        ),
      ),
      home: widget.initialScreen ??
          (session == null
              ? SignInScreen(security: _security, onLogin: _signedIn)
              : HomeScreen(onSignOut: _signOut)),
    );
    return session == null ? app : SessionScope(session: session, child: app);
  }
}
