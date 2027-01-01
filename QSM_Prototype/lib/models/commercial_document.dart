enum CommercialDocumentKind {
  invoice('Facture', 'FAC', 'sales.read'),
  receipt('Reçu de paiement', 'REC', 'cash.manage'),
  creditNote('Avoir client', 'AV', 'sales.return'),
  consignmentReturn('Reçu de retour de consigne', 'RC', 'sales.return');

  const CommercialDocumentKind(this.title, this.prefix, this.sourcePermission);

  final String title;
  final String prefix;
  final String sourcePermission;
}

class BusinessIdentity {
  const BusinessIdentity({
    this.name = '',
    this.address = '',
    this.phone = '',
    this.email = '',
    this.taxId = '',
    this.currency = 'XOF',
    this.logoBase64 = '',
  });

  factory BusinessIdentity.fromJson(Map<String, dynamic> json) =>
      BusinessIdentity(
        name: json['name'] as String? ?? '',
        address: json['address'] as String? ?? '',
        phone: json['phone'] as String? ?? '',
        email: json['email'] as String? ?? '',
        taxId: json['taxId'] as String? ?? '',
        currency: json['currency'] as String? ?? 'XOF',
        logoBase64: json['logoBase64'] as String? ?? '',
      );

  final String name;
  final String address;
  final String phone;
  final String email;
  final String taxId;
  final String currency;
  final String logoBase64;

  Map<String, Object?> toJson() => {
        'name': name,
        'address': address,
        'phone': phone,
        'email': email,
        'taxId': taxId,
        'currency': currency,
        'logoBase64': logoBase64,
      };
}

class CommercialDocument {
  const CommercialDocument({
    required this.kind,
    required this.number,
    required this.issuedOn,
    required this.issuer,
    required this.fields,
    required this.columns,
    required this.lines,
    required this.totals,
  });

  factory CommercialDocument.fromJson(Map<String, dynamic> json) =>
      CommercialDocument(
        kind: CommercialDocumentKind.values.byName(json['kind'] as String),
        number: json['number'] as String,
        issuedOn: json['issuedOn'] as String,
        issuer:
            BusinessIdentity.fromJson(json['issuer'] as Map<String, dynamic>),
        fields: Map<String, String>.from(json['fields'] as Map),
        columns: List<String>.from(json['columns'] as List),
        lines: (json['lines'] as List)
            .map((row) => List<String>.from(row as List))
            .toList(),
        totals: Map<String, int>.from(json['totals'] as Map),
      );

  final CommercialDocumentKind kind;
  final String number;
  final String issuedOn;
  final BusinessIdentity issuer;
  final Map<String, String> fields;
  final List<String> columns;
  final List<List<String>> lines;
  final Map<String, int> totals;

  Map<String, Object?> toJson() => {
        'kind': kind.name,
        'number': number,
        'issuedOn': issuedOn,
        'issuer': issuer.toJson(),
        'fields': fields,
        'columns': columns,
        'lines': lines,
        'totals': totals,
      };
}
