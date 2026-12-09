class CashPaymentInput {
  final String? saleId;
  final String? customerId;
  final String cashRegisterId;
  final String sessionId;
  final String paymentMethod;
  final int amountMinor;
  final String? reference;
  final String? note;

  const CashPaymentInput({
    this.saleId,
    this.customerId,
    required this.cashRegisterId,
    required this.sessionId,
    required this.paymentMethod,
    required this.amountMinor,
    this.reference,
    this.note,
  });
}
