import 'package:flutter/widgets.dart';

import '../data/security_repository.dart';

class SessionScope extends InheritedWidget {
  const SessionScope({super.key, required this.session, required super.child});

  final QsmSession session;

  static QsmSession? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SessionScope>()?.session;

  @override
  bool updateShouldNotify(SessionScope oldWidget) =>
      session != oldWidget.session;
}
