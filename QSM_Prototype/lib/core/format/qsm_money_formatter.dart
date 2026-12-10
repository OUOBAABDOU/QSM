abstract final class QsmMoneyFormatter {
  static final _thousands = RegExp(r'\B(?=(\d{3})+(?!\d))');

  /// QSM stores report amounts as integers scaled by 100, including XOF.
  static String formatMinor(int amount, {String currencyCode = 'XOF'}) {
    final raw = amount.toString();
    final negative = raw.startsWith('-');
    final digits = (negative ? raw.substring(1) : raw).padLeft(3, '0');
    final whole = digits.substring(0, digits.length - 2);
    final cents = digits.substring(digits.length - 2);
    final grouped = whole.replaceAllMapped(_thousands, (_) => '\u202F');
    final currency =
        currencyCode.toUpperCase() == 'XOF' ? 'FCFA' : currencyCode;
    return '${negative ? '−' : ''}$grouped${cents == '00' ? '' : ',$cents'}'
        '\u00A0$currency';
  }
}
