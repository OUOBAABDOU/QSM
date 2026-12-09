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

String formatAmount(int minor) {
  final absolute = minor.abs();
  final sign = minor < 0 ? '-' : '';
  return '$sign${absolute ~/ 100},${(absolute % 100).toString().padLeft(2, '0')}';
}
