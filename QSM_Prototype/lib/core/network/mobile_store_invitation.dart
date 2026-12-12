import 'qsm_api_client.dart';

class MobileStoreInvitation {
  MobileStoreInvitation({
    required String address,
    required this.fingerprint,
    required this.storeId,
    required this.login,
    required this.code,
  }) : address = QsmApiClient.localServer(address, fingerprint).origin {
    if (!RegExp(r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$')
            .hasMatch(storeId) ||
        login.trim().isEmpty ||
        login.length > 120 ||
        !RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(code)) {
      throw const FormatException('Invitation QSM invalide.');
    }
  }

  final String address, fingerprint, storeId, login, code;

  static MobileStoreInvitation parse(String value) {
    if (value.length > 1500) {
      throw const FormatException('Invitation QSM invalide.');
    }
    final uri = Uri.tryParse(value.trim());
    if (uri == null ||
        uri.scheme != 'qsm' ||
        uri.host != 'associer' ||
        uri.path.isNotEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasPort ||
        uri.hasFragment ||
        uri.queryParametersAll.length != 6 ||
        uri.queryParametersAll.values.any((values) => values.length != 1) ||
        uri.queryParameters['v'] != '1') {
      throw const FormatException(
          'Scanne un QR d’association affiché par QSM.');
    }
    final fields = uri.queryParameters;
    return MobileStoreInvitation(
      address: fields['adresse'] ?? '',
      fingerprint: fields['empreinte'] ?? '',
      storeId: fields['magasin'] ?? '',
      login: fields['compte'] ?? '',
      code: fields['code'] ?? '',
    );
  }

  String encode() => Uri(
        scheme: 'qsm',
        host: 'associer',
        queryParameters: {
          'v': '1',
          'adresse': address,
          'empreinte': fingerprint,
          'magasin': storeId,
          'compte': login,
          'code': code,
        },
      ).toString();

  static String wifi(String name, String password) {
    String escape(String value) =>
        value.replaceAllMapped(RegExp(r'[\\;,:"]'), (match) => '\\${match[0]}');
    return 'WIFI:T:WPA;S:${escape(name)};P:${escape(password)};;';
  }
}
