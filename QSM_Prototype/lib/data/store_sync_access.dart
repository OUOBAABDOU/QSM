import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'store_device_repository.dart';

class StoreSyncAccess {
  static Future<File> _file() async => File(p.join(
        (await getApplicationSupportDirectory()).path,
        'qsm_sync',
        'access.json',
      ));

  static Future<String?> read(StoreDeviceLink link) async {
    try {
      final file = await _file();
      final data = jsonDecode(await file.readAsString());
      if (data is! Map ||
          data['device_id'] != link.deviceId ||
          data['store_id'] != link.storeId ||
          data['login'] != link.login ||
          data['token'] is! String ||
          data['expires_at'] is! String) {
        return null;
      }
      final expiry = DateTime.tryParse(data['expires_at'] as String);
      if (expiry == null || !expiry.isAfter(DateTime.now())) return null;
      return data['token'] as String;
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }

  static Future<void> save(
      StoreDeviceLink link, String token, String expiry) async {
    final file = await _file();
    await file.parent.create(recursive: true);
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(
        jsonEncode({
          'device_id': link.deviceId,
          'store_id': link.storeId,
          'login': link.login,
          'token': token,
          'expires_at': expiry,
        }),
        flush: true);
    await temporary.rename(file.path);
  }

  static Future<void> invalidate(StoreDeviceLink link, String token) async {
    if (await read(link) == token) await (await _file()).delete();
  }
}
