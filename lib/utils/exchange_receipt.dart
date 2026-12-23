/// L2.1: everything the ONE printed exchange receipt shows — what came back, what was taken, the exchange credit (from which sale), the real
/// money for the difference (paid by the customer / paid back by the store) and the net. Built from the server's exchange result; the invoice of
/// the new sale and the credit note stay available to reprint separately.
class ExchangeReceiptLine {
  const ExchangeReceiptLine(this.name, this.qty, this.amountMinor);
  final String name;
  final int qty;
  final int amountMinor;
}

class ExchangeReceiptMoney {
  const ExchangeReceiptMoney(this.method, this.amountMinor, {this.detail});
  final String method; // cash | card | other | store_credit
  final int amountMinor;
  final String? detail; // e.g. "slip AP123 ····4242"
}

class ExchangeReceipt {
  const ExchangeReceipt({
    required this.currency,
    required this.exponent,
    required this.returned,
    required this.taken,
    required this.returnedMinor,
    required this.newMinor,
    required this.exchangeCreditMinor,
    required this.netMinor,
    this.paidByCustomer = const [],
    this.paidBack = const [],
    this.fromSaleNumber,
    this.newSaleNumber,
    this.creditNoteNumber,
    this.storeName,
    this.when,
    this.change,
  });
  final String currency;
  final int exponent;
  final List<ExchangeReceiptLine> returned;
  final List<ExchangeReceiptLine> taken;
  final int returnedMinor;
  final int newMinor;
  final int exchangeCreditMinor;
  /// new − returned: positive = the customer paid it, negative = the store gave it back, 0 = even
  final int netMinor;
  final List<ExchangeReceiptMoney> paidByCustomer;
  final List<ExchangeReceiptMoney> paidBack;
  final String? fromSaleNumber;
  final String? newSaleNumber;
  final String? creditNoteNumber;
  final String? storeName;
  final DateTime? when;
  final int? change;
}
