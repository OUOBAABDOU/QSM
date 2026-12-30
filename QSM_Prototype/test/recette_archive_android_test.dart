import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:qsm/data/app_database.dart';
import 'package:qsm/data/local_backup_repository.dart';
import 'package:qsm/data/security_repository.dart';

class _TemporaryDocuments extends PathProviderPlatform {
  _TemporaryDocuments(this.root);
  final Directory root;

  @override
  Future<String?> getApplicationDocumentsPath() async => root.path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final archivePath = Platform.environment['QSM_TEST_ANDROID_BACKUP'];
  final password = Platform.environment['QSM_TEST_BACKUP_PASSPHRASE'];

  test('Restaurer une archive Android dans une base Windows temporaire',
      () async {
    final previous = PathProviderPlatform.instance;
    final root = await Directory.systemTemp.createTemp('qsm-archive-android-');
    PathProviderPlatform.instance = _TemporaryDocuments(root);
    try {
      await AppDatabase.instance.initialize();
      final security = SecurityRepository(AppDatabase.instance.db);
      const localPassword = 'Phrase locale de test QSM';
      await security.createOwner(
          username: 'owner',
          displayName: 'Test local',
          password: localPassword);
      final actor =
          (await security.login('owner', localPassword, platform: 'test'))!;
      final repository = LocalBackupRepository(actor);
      final archive = await File(archivePath!).readAsBytes();
      await expectLater(
          repository.prepareRestore(archive, 'incorrect'), throwsStateError);
      final prepared = await repository.prepareRestore(archive, password!);
      try {
        await AppDatabase.instance.restore(prepared);
      } finally {
        await prepared.discard();
      }
      final db = AppDatabase.instance.db;
      expect(await db.rawQuery('PRAGMA integrity_check'), [
        {'integrity_check': 'ok'}
      ]);
      expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
      final sales = await db.rawQuery(
          "SELECT document_number FROM sales_documents WHERE document_number IN ('V001', 'V002') ORDER BY document_number");
      expect(sales.map((row) => row['document_number']), ['V001', 'V002']);
      expect(await db.query('sale_returns'), isNotEmpty);
      expect(await db.query('qsm_sessions'), isEmpty);
    } finally {
      if (AppDatabase.instance.isOpen) await AppDatabase.instance.db.close();
      PathProviderPlatform.instance = previous;
      await root.delete(recursive: true);
    }
  },
      skip: archivePath == null || password == null,
      timeout: const Timeout(Duration(minutes: 3)));
}
