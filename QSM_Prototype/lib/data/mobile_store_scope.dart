import 'package:sqflite/sqflite.dart';

enum MobileStoreScope {
  standalone,
  host,
  guest;

  static Future<MobileStoreScope> of(DatabaseExecutor db) async {
    final available = await db.rawQuery(
        "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'qsm_mobile_host'");
    if (available.isEmpty) return standalone;
    final host = (await db.rawQuery('''
      SELECT h.device_id, s.value AS installation FROM qsm_mobile_host h
      LEFT JOIN qsm_settings s ON s.key = 'install_device_id'
    ''')).singleOrNull;
    if (host != null) {
      return host['device_id'] == host['installation']
          ? MobileStoreScope.host
          : guest;
    }
    final associated = await db.rawQuery('''
      SELECT 1 FROM qsm_store_devices d WHERE d.tls_fingerprint IS NOT NULL AND (
        d.store_id IN (SELECT store_id FROM qsm_starting_stock) OR
        d.device_id IN (SELECT value FROM qsm_settings WHERE key = 'install_device_id')
      )
    ''');
    return associated.isEmpty ? standalone : guest;
  }

  static Future<void> requireStandaloneStock(
      DatabaseExecutor db, String action) async {
    if (await of(db) != standalone) {
      throw StateError(
          '$action demande un magasin en mode local. Le stock du téléphone hôte se partage par les réceptions et les ventes.');
    }
  }
}
