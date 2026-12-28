// One ReceiptData feeds the PDF, the thermal print and the shared text — so these assertions cover all three.
// Currency and decimals come from the SALE; VOID / REFUNDED / COPY banners, tax rate, tenders, change, refunds.

import 'package:flutter_test/flutter_test.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_admin_models.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_sale_model.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_settings_model.dart';
import 'package:solvexo_pos/utils/receipt_data.dart';
import 'package:solvexo_pos/utils/receipt_escpos_builder.dart';
import 'package:solvexo_pos/utils/receipt_pdf_builder.dart';

PosSaleModel sale({
  String currency = 'USD',
  int exp = 2,
  String status = 'completed',
  List<PosPaymentLine> payments = const [],
  double changeGiven = 0,
  double refunded = 0,
  List<PosRefundRecord> refunds = const [],
  double total = 58.42,
}) =>
    PosSaleModel(
      id: 'abc', saleNumber: 'POS-00007', storeId: 's', sessionId: 'x', registerId: 'r', employeeId: 'e', employeeName: 'Cal Cashier',
      items: const [PosSaleItemModel(saleItemId: 'i1', productId: 'p', name: 'Tea', qty: 3, price: 19.99, lineTotal: 59.97, refundedQty: 0)],
      discount: 6, tax: 4.45, subtotal: 59.97, total: total, paymentMethod: payments.length > 1 ? 'split' : 'cash', customerName: 'Walk-in', notes: '',
      status: status, createdAt: DateTime(2026, 11, 2, 14, 5), refundedAmount: refunded,
      currency: currency, currencyExponent: exp, payments: payments, changeGiven: changeGiven,
      discountType: 'percent', discountValue: 10, taxRate: 0.0825, refunds: refunds,
    );

const settings = PosSettingsModel(storeId: 's', taxRate: 0.0825, businessName: 'Tea House', businessAddress: '1 Main St', businessTaxId: 'NTN 123', receiptHeader: 'Thanks!', receiptFooter: 'No returns after 7 days');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized(); // rootBundle (fonts) + the ESC/POS capability profile need it

  test('carries address, tax id, cashier, receipt number, formatted date, unit price, tax rate and discount %', () {
    final d = ReceiptData.fromSale(sale(payments: const [PosPaymentLine(method: 'cash', amount: 58.42)]), settings);
    expect(d.businessName, 'Tea House');
    expect(d.address, '1 Main St');
    expect(d.taxId, 'NTN 123');
    expect(d.cashier, 'Cal Cashier');
    expect(d.receiptNumber, 'POS-00007');
    expect(d.dateText, '2026-11-02 14:05');
    expect(d.lines.single.qtyAndPrice, contains('3 × '));
    expect(d.lines.single.qtyAndPrice, contains('19.99'));
    expect(d.discountLabel, 'Discount (10%)');
    expect(d.taxLabel, 'Tax (8.25%)');
    expect(d.total, '\$58.42');
  });

  test('every reprint is marked COPY', () => expect(ReceiptData.fromSale(sale(), settings).isCopy, isTrue));

  test('a VOIDED sale prints a VOID banner; refunded / partially refunded likewise', () {
    expect(ReceiptData.fromSale(sale(status: 'voided'), settings).banner, 'VOID');
    expect(ReceiptData.fromSale(sale(status: 'refunded', refunded: 58.42), settings).banner, 'REFUNDED');
    expect(ReceiptData.fromSale(sale(status: 'partially_refunded', refunded: 10), settings).banner, 'PARTIALLY REFUNDED');
    expect(ReceiptData.fromSale(sale(), settings).banner, isNull);
  });

  test('split tender: one row per tender, cash tendered + change, card reference', () {
    final d = ReceiptData.fromSale(
      sale(payments: const [PosPaymentLine(method: 'card', amount: 30, reference: 'AUTH-9'), PosPaymentLine(method: 'cash', amount: 28.42, tendered: 40)], changeGiven: 11.58),
      settings,
    );
    expect(d.payments.map((p) => p.label), ['Card', 'Cash']);
    expect(d.payments[0].detail, 'Ref AUTH-9');
    expect(d.payments[1].detail, 'Tendered \$40.00');
    expect(d.change, '\$11.58');
  });

  test('a sale from before split tender still prints one payment line for the whole total', () {
    final d = ReceiptData.fromSale(sale(), settings);
    expect(d.payments.single.label, 'Cash');
    expect(d.payments.single.amount, '\$58.42');
  });

  test('refund rows say what came back and to which tenders', () {
    final d = ReceiptData.fromSale(
      sale(status: 'partially_refunded', refunded: 20, refunds: const [PosRefundRecord(amount: 20, kind: 'partial', tenders: [PosPaymentLine(method: 'card', amount: 20)])]),
      settings,
    );
    expect(d.refunds.single.label, 'Partial refund — to card');
    expect(d.refunds.single.amount, '-\$20.00');
    expect(d.totalRefunded, '\$20.00');
  });

  test('JPY: no decimals anywhere; KWD: three', () {
    final jpy = ReceiptData.fromSale(sale(currency: 'JPY', exp: 0, total: 934), null);
    expect(jpy.total, isNot(contains('.')));
    expect(jpy.total, contains('934'));
    final kwd = ReceiptData.fromSale(sale(currency: 'KWD', exp: 3, total: 3.428), null);
    expect(kwd.total, endsWith('3.428'));
  });

  test('thermal-safe money uses the screen symbol when it is plain ASCII (the same format as the UI)', () {
    final d = ReceiptData.fromSale(sale(currency: 'JPY', exp: 0, total: 934), null, asciiSafeMoney: true);
    expect(d.total, 'JPY 934');
    expect(ReceiptData.fromSale(sale(), null, asciiSafeMoney: true).total, r'$58.42');
  });

  test('plain text includes banner, COPY, tax id, tenders, refunds and footer', () {
    final text = ReceiptData.fromSale(sale(status: 'voided'), settings).toPlainText();
    expect(text, contains('*** VOID ***'));
    expect(text, contains('COPY'));
    expect(text, contains('NTN 123'));
    expect(text, contains('Tax (8.25%)'));
    expect(text, contains('No returns after 7 days'));
  });

  test('the PDF and ESC/POS renderers produce output from the same data', () async {
    final d = ReceiptData.fromSale(sale(payments: const [PosPaymentLine(method: 'cash', amount: 58.42)]), settings);
    final pdf = await ReceiptPdfBuilder.build(data: d);
    expect(pdf.length, greaterThan(500));
    expect(String.fromCharCodes(pdf.take(5)), '%PDF-');
    final thermal = await ReceiptEscPosBuilder.build(data: ReceiptData.fromSale(sale(), settings, asciiSafeMoney: true));
    expect(thermal, isNotEmpty);
  });

  test('non-Latin names do not crash the thermal builder', () async {
    final s = sale();
    final d = ReceiptData(
      receiptNumber: '1', dateText: 'x', customer: 'محمد', lines: const [ReceiptLine(name: 'شاي', qtyAndPrice: '1 × USD 1.00', total: 'USD 1.00')],
      subtotal: 'USD 1.00', total: 'USD 1.00', payments: const [], isCopy: true,
    );
    expect(s, isNotNull);
    expect(await ReceiptEscPosBuilder.build(data: d), isNotEmpty);
  });

  test('a split-tender refund prints one row per tender: what went to the card and the cash that left the drawer', () {
    final d = ReceiptData.fromSale(
      sale(status: 'refunded', refunded: 58.42, refunds: const [
        PosRefundRecord(amount: 58.42, kind: 'full', tenders: [PosPaymentLine(method: 'card', amount: 30), PosPaymentLine(method: 'cash', amount: 28.42)]),
      ]),
      settings,
    );
    expect(d.refunds.map((r) => '${r.label} ${r.amount}'), ['Refund — to card -\$30.00', 'Refund — cash returned -\$28.42']);
  });

  // G4.4: the owner's receipt designer decides what prints (defaults = everything, exactly as before)
  group('receipt designer options', () {
    PosSettingsModel withOptions(Map<String, dynamic> o) => PosSettingsModel.fromJson({...settings.toCacheJson(), 'receiptOptions': o});

    test('defaults print everything as before; the cache keeps the options', () {
      final d = ReceiptData.fromSale(sale(), PosSettingsModel.fromJson(settings.toCacheJson()));
      expect([d.address, d.taxId, d.cashier, d.customer, d.taxLabel, d.footer], ['1 Main St', 'NTN 123', 'Cal Cashier', 'Walk-in', 'Tax (8.25%)', 'No returns after 7 days']);
      final cached = PosSettingsModel.fromJson(withOptions({'showTaxId': false, 'promoText': 'Eid sale'}).toCacheJson());
      expect([cached.receiptOptions.showTaxId, cached.receiptOptions.promoText], [false, 'Eid sale']);
    });

    test('each switch hides its line on the thermal print and the PDF; the promotion line sits above the footer', () async {
      final s = withOptions({'showStoreAddress': false, 'showTaxId': false, 'showCashierName': false, 'showCustomerName': false, 'showTaxBreakdown': false, 'promoText': 'Eid sale 10% off'});
      final d = ReceiptData.fromSale(sale(), s, asciiSafeMoney: true);
      expect([d.address, d.taxId, d.cashier, d.customer], [null, null, null, null]);
      expect(d.taxLabel, 'Tax', reason: 'the tax amount always prints; only the rate breakdown is optional');
      expect(d.footer, 'Eid sale 10% off\nNo returns after 7 days');
      final text = String.fromCharCodes(await ReceiptEscPosBuilder.build(data: d));
      for (final gone in ['1 Main St', 'NTN 123', 'Cal Cashier', 'Customer']) {
        expect(text, isNot(contains(gone)), reason: gone);
      }
      expect(text, contains('Eid sale 10% off'));
      expect(await ReceiptPdfBuilder.build(data: d), isNotEmpty);
    });

    test('the offline receipt follows the same switches', () {
      final s = withOptions({'showCashierName': false, 'showCustomerName': false});
      final d = ReceiptData.forOfflineSale(
        provisionalNumber: 'OFF-1',
        madeAt: DateTime(2026, 11, 2, 14),
        settings: s,
        currency: 'USD',
        exponent: 2,
        items: const [(name: 'Tea', qty: 1, unitPrice: 2.0)],
        subtotal: 2,
        discount: 0,
        tax: 0,
        total: 2,
        payments: const [(method: 'cash', amount: 2.0, reference: null)],
        change: 0,
        cashier: 'Cal',
        customer: 'Bilal',
      );
      expect([d.cashier, d.customer], [null, null]);
      expect(const ReceiptOptions().showCustomerName, isTrue);
    });

    test('a weighed line reads "0.600 kg × Rs200.00/kg = Rs120.00", never "1 × Rs120.00" (offline)', () {
      final d = ReceiptData.forOfflineSale(
        provisionalNumber: 'OFF-2',
        madeAt: DateTime(2026, 11, 2, 14),
        currency: 'PKR',
        exponent: 2,
        items: const [(name: 'Apples', qty: 1, unitPrice: 120.0), (name: 'Tea', qty: 2, unitPrice: 5.0)],
        weighed: const [(kg: 0.6, perKg: 200.0), null],
        subtotal: 130,
        discount: 0,
        tax: 0,
        total: 130,
        payments: const [(method: 'cash', amount: 130.0, reference: null)],
        change: 0,
      );
      expect(d.lines[0].name, 'Apples');
      expect(d.lines[0].qtyAndPrice, '0.600 kg × Rs200.00/kg = Rs120.00');
      expect(d.lines[0].total, 'Rs120.00');
      expect(d.lines[1].qtyAndPrice, '2 × Rs5.00');
      expect(d.lines[0].qtyAndPrice.contains('1 ×'), isFalse);
    });
  });
}
