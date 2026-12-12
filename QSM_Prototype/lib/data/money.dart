const paymentMethods = {
  'cash': 'Espèces',
  'mobile_money': 'Mobile money',
  'card': 'Carte',
  'bank_transfer': 'Virement',
  'other': 'Autre',
};

int amountInMinorUnits(num amount) {
  final scaled = amount.toDouble() * 100;
  if (!scaled.isFinite || scaled < 0 || scaled > 9007199254740991) {
    throw ArgumentError('Montant invalide ou trop élevé.');
  }
  return scaled.round();
}

int? parseMinorAmount(String? value) {
  const maximum = 9007199254740991;
  final match = RegExp(
    r'^(\d+)(?:[,.](\d{1,2}))?$',
  ).firstMatch((value ?? '').trim());
  if (match == null) return null;
  final whole = int.tryParse(match[1]!);
  if (whole == null || whole > maximum ~/ 100) return null;
  final cents = int.parse((match[2] ?? '').padRight(2, '0'));
  final minor = whole * 100 + cents;
  return minor <= maximum ? minor : null;
}

String formatAmount(int minor) {
  final absolute = minor.abs();
  final sign = minor < 0 ? '-' : '';
  return '$sign${absolute ~/ 100},${(absolute % 100).toString().padLeft(2, '0')}';
}
