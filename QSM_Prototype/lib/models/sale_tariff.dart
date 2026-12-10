enum SaleTariff {
  retail('RETAIL', 'Détail'),
  wholesale('WHOLESALE', 'Gros'),
  professional('PROFESSIONAL', 'Professionnel');

  const SaleTariff(this.code, this.label);

  final String code;
  final String label;

  String get saleChannel => this == wholesale ? 'WHOLESALE' : 'RETAIL';

  static SaleTariff? fromCode(Object? code) =>
      values.where((tariff) => tariff.code == code).firstOrNull;
}
