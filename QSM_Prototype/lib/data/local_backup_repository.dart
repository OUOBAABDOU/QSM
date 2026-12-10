import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

import 'local_documents_migration.dart';
import 'security_repository.dart';

class LocalBackupRepository {
  LocalBackupRepository(this.session);

  final QsmSession session;
  static const maximumFileSize = 64 * 1024 * 1024;
  static const extension = 'qsmbackup';

  File get previousBackup =>
      File('${session.repository.db.path}.before-restore.$extension');

  Future<Uint8List> create(String password) async {
    if (password.runes.length < 12) {
      throw ArgumentError(
          'Saisir une phrase secrète d’au moins 12 caractères.');
    }
    await session.check('backup.manage');
    final source = session.repository.db.path;
    final bytes = await _exportInWorker(source, password);
    await session.check('backup.manage');
    return bytes;
  }

  Future<void> recordExport() => session.repository.db.transaction((txn) async {
        await session.check('backup.manage', executor: txn);
        await session.audit(txn, 'LOCAL_BACKUP_EXPORTED', 'backup', null);
      });

  Future<PreparedLocalBackup> prepareRestore(
      Uint8List archive, String password) async {
    final db = session.repository.db;
    await session.check('backup.manage');
    final parent = p.dirname(db.path);
    final version = await db.getVersion();
    final work = await _prepareInWorker(parent, version, archive, password);
    try {
      await db.transaction((txn) async {
        await session.check('backup.manage', executor: txn);
        await session.audit(
            txn, 'LOCAL_BACKUP_RESTORE_REQUESTED', 'backup', null);
      });
      return PreparedLocalBackup._(work, password);
    } catch (_) {
      await Directory(work).delete(recursive: true);
      rethrow;
    }
  }
}

class PreparedLocalBackup {
  PreparedLocalBackup._(this._work, this._password);

  final String _work;
  final String _password;

  Future<void> restoreInto(String destination) =>
      _restoreInWorker(_work, _password, destination);

  Future<void> discard() => Directory(_work).delete(recursive: true);
}

final _magic = Uint8List.fromList(ascii.encode('QSM-BACKUP-1\n'));
const _saltLength = 16;
const _nonceLength = 12;
const _macLength = 16;
int get _headerLength =>
    _magic.length + _saltLength + _nonceLength + _macLength;

Future<SecretKey> _key(String password, List<int> salt) => Argon2id(
      parallelism: 1,
      memory: 32 * 1024,
      iterations: 2,
      hashLength: 32,
    ).deriveKeyFromPassword(password: password, nonce: salt);

Future<Uint8List> _encrypt(Uint8List database, String password) async {
  final random = Random.secure();
  final salt = List<int>.generate(_saltLength, (_) => random.nextInt(256));
  final cipher = AesGcm.with256bits();
  final secret = await _key(password, salt);
  final encrypted =
      await cipher.encrypt(database, secretKey: secret, aad: _magic);
  final bytes = BytesBuilder(copy: false)
    ..add(_magic)
    ..add(salt)
    ..add(encrypted.nonce)
    ..add(encrypted.mac.bytes)
    ..add(encrypted.cipherText);
  return bytes.takeBytes();
}

Future<Uint8List> _decrypt(Uint8List file, String password) async {
  if (file.length <= _headerLength ||
      file.length > LocalBackupRepository.maximumFileSize) {
    throw const FormatException('Taille de fichier de sauvegarde invalide.');
  }
  for (var index = 0; index < _magic.length; index++) {
    if (file[index] != _magic[index]) {
      throw const FormatException('Choisir une sauvegarde chiffrée de QSM.');
    }
  }
  final saltEnd = _magic.length + _saltLength;
  final nonceEnd = saltEnd + _nonceLength;
  final salt = Uint8List.sublistView(file, _magic.length, saltEnd);
  final nonce = Uint8List.sublistView(file, saltEnd, nonceEnd);
  final tag = Uint8List.sublistView(file, nonceEnd, _headerLength);
  final encrypted = Uint8List.sublistView(file, _headerLength);
  final secret = await _key(password, salt);
  try {
    final clear = await AesGcm.with256bits().decrypt(
      SecretBox(encrypted, nonce: nonce, mac: Mac(tag)),
      secretKey: secret,
      aad: _magic,
    );
    return clear is Uint8List ? clear : Uint8List.fromList(clear);
  } on SecretBoxAuthenticationError {
    throw StateError('Phrase secrète incorrecte ou sauvegarde altérée.');
  }
}

Future<Uint8List> _exportInWorker(String source, String password) =>
    Isolate.run(() => _export(source, password));

Future<Uint8List> _export(String source, String password) async {
  final work = await Directory(p.dirname(source)).createTemp('.qsm-backup-');
  try {
    final snapshot = File(p.join(work.path, 'snapshot.db'));
    await _copy(source, snapshot.path);
    final db = sqlite.sqlite3.open(snapshot.path);
    try {
      _validate(db, db.userVersion);
      db.execute('DELETE FROM qsm_sessions');
      db.execute("DELETE FROM qsm_settings WHERE key = 'install_device_id'");
    } finally {
      db.close();
    }
    if (await snapshot.length() + _headerLength >
        LocalBackupRepository.maximumFileSize) {
      throw StateError('La sauvegarde dépasse la limite de 64 Mio.');
    }
    final plaintext = await snapshot.readAsBytes();
    try {
      return await _encrypt(plaintext, password);
    } finally {
      plaintext.fillRange(0, plaintext.length, 0);
    }
  } finally {
    await work.delete(recursive: true);
  }
}

Future<String> _prepareInWorker(
        String parent, int version, Uint8List archive, String password) =>
    Isolate.run(() => _prepare(parent, version, archive, password));

Future<String> _prepare(
    String parent, int version, Uint8List archive, String password) async {
  final clear = await _decrypt(archive, password);
  final work = await Directory(parent).createTemp('.qsm-restore-');
  try {
    final candidate = File(p.join(work.path, 'restore.db'));
    await candidate.writeAsBytes(clear, flush: true);
    final db =
        sqlite.sqlite3.open(candidate.path, mode: sqlite.OpenMode.readWrite);
    try {
      _validate(db, version);
      db.execute('DELETE FROM qsm_sessions');
      db.execute("DELETE FROM qsm_settings WHERE key = 'install_device_id'");
    } finally {
      db.close();
    }
    return work.path;
  } catch (_) {
    await work.delete(recursive: true);
    rethrow;
  } finally {
    clear.fillRange(0, clear.length, 0);
  }
}

Future<void> _restoreInWorker(
        String work, String password, String destination) =>
    Isolate.run(() async {
      final archived = await _export(destination, password);
      final saved = File(p.join(work, 'before-restore.qsmbackup'));
      await saved.writeAsBytes(archived, flush: true);
      await saved.rename('$destination.before-restore.qsmbackup');

      final candidate = p.join(work, 'restore.db');
      final previous =
          sqlite.sqlite3.open(destination, mode: sqlite.OpenMode.readOnly);
      final sequences = _sequences(previous);

      final restored =
          sqlite.sqlite3.open(candidate, mode: sqlite.OpenMode.readWrite);
      try {
        for (final row in sequences) {
          final kind = row['kind'];
          final last = row['last_issued'] as int;
          restored.execute(
            'INSERT OR IGNORE INTO commercial_document_sequences VALUES (?, ?)',
            [kind, last],
          );
          restored.execute(
            'UPDATE commercial_document_sequences SET last_issued = MAX(last_issued, ?) WHERE kind = ?',
            [last, kind],
          );
        }
      } finally {
        restored.close();
      }
      await _copy(candidate, destination);
    });

sqlite.ResultSet _sequences(sqlite.Database database) {
  try {
    return database.select('SELECT * FROM commercial_document_sequences');
  } finally {
    database.close();
  }
}

void _validate(sqlite.Database db, int supportedVersion) {
  db.execute('PRAGMA trusted_schema = OFF');
  if (db.select('PRAGMA application_id').single.values.single !=
          qsmDatabaseApplicationId ||
      db.userVersion < localBackupMinimumSchemaVersion ||
      db.userVersion > supportedVersion) {
    throw StateError('Cette sauvegarde nécessite une autre version de QSM.');
  }
  final integrity = db.select('PRAGMA integrity_check');
  if (integrity.length != 1 ||
      integrity.single.values.single != 'ok' ||
      db.select('PRAGMA foreign_key_check').isNotEmpty) {
    throw StateError('La base de la sauvegarde est endommagée.');
  }
  if (db.select('SELECT 1 FROM qsm_users LIMIT 1').isEmpty) {
    throw StateError('Cette sauvegarde ne contient aucun compte local.');
  }
  db.select('SELECT last_issued FROM commercial_document_sequences LIMIT 1');
}

Future<void> _copy(String source, String destination) async {
  final from = sqlite.sqlite3.open(source, mode: sqlite.OpenMode.readOnly);
  try {
    final to = sqlite.sqlite3.open(destination);
    try {
      // A single SQLite backup step commits the complete destination at once.
      await from.backup(to, nPage: -1).drain<void>();
    } finally {
      to.close();
    }
  } finally {
    from.close();
  }
}
