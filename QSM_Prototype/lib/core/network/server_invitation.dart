/// Invitation affichée en QR par le serveur QSM pour qu'un appareil pilote
/// rejoigne le magasin sans saisir de compte ni de mot de passe.
class ServerJoinInvitation {
  ServerJoinInvitation({
    required String address,
    required this.login,
    required this.code,
  }) : address = _parseAddress(address) {
    if (login.trim().isEmpty ||
        login.length > 64 ||
        !RegExp(r'^[0-9A-Fa-f]{4}-?[0-9A-Fa-f]{4}-?[0-9A-Fa-f]{4}$')
            .hasMatch(code)) {
      throw const FormatException('Invitation QSM invalide.');
    }
  }

  final String address, login, code;

  static String _parseAddress(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.path.isNotEmpty) {
      throw const FormatException('Adresse de serveur invalide.');
    }
    return uri.origin;
  }

  static ServerJoinInvitation parse(String value) {
    if (value.length > 1200) {
      throw const FormatException('Invitation QSM invalide.');
    }
    final uri = Uri.tryParse(value.trim());
    if (uri == null ||
        uri.scheme != 'qsm' ||
        uri.host != 'serveur' ||
        uri.path.isNotEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasPort ||
        uri.hasFragment ||
        uri.queryParametersAll.length != 4 ||
        uri.queryParametersAll.values.any((values) => values.length != 1) ||
        uri.queryParameters['v'] != '1') {
      throw const FormatException(
          'Scanne un QR d’invitation affiché par le serveur QSM.');
    }
    final fields = uri.queryParameters;
    return ServerJoinInvitation(
      address: fields['adresse'] ?? '',
      login: fields['compte'] ?? '',
      code: fields['code'] ?? '',
    );
  }

  String encode() => Uri(
        scheme: 'qsm',
        host: 'serveur',
        queryParameters: {
          'v': '1',
          'adresse': address,
          'compte': login,
          'code': code,
        },
      ).toString();
}
