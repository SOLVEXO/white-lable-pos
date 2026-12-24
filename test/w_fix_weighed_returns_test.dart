// FIX-2: returns / exchanges by weight — partial weight, credit = price × returned weight with the sale's rounding, the scale-label scan on the
// returns screen, the on-device ledger (grams + per-kg price) and the offline return path.
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/components/reason_picker_sheet.dart';
import 'package:solvexo_pos/app/data/models/pos/pos_sale_model.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/data/scale/scale_barcode.dart';
import 'package:solvexo_pos/app/modules/pos_returns/controllers/pos_return_controller.dart';
import 'package:solvexo_pos/utils/offline_returns.dart';
import 'package:solvexo_pos/utils/sale_ledger.dart';

class _MockRepo extends Mock implements PosRepository {}

// 1.234 kg at 750.00/kg = 925.50 → 92550 minor, tax 0
PosSaleModel weighedSale({num refunded = 0}) => PosSaleModel.fromJson({
  '_id': 'sale-1', 'saleNumber': 'POS-1', 'storeId': 'store-1', 'sessionId': 's', 'registerId': 'r', 'employeeId': 'e', 'status': 'completed',
  'currency': 'PKR', 'currencyExponent': 2, 'subtotal': 925.5, 'discount': 0, 'tax': 0, 'total': 925.5, 'paymentMethod': 'cash', 'createdAt': '2026-11-06T10:00:00.000Z',
  'items': [
    {'_id': 'w1', 'productId': 'p1', 'variantId': 'v1', 'name': 'Apples', 'sku': '00042', 'qty': 1.234, 'price': 750.0, 'lineTotal': 925.5, 'refundedQty': refunded, 'netMinor': 92550, 'taxMinor': 0},
  ],
  'payments': [{'method': 'cash', 'amount': 925.5}],
});

void main() {
  late _MockRepo repo;
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    Get.testMode = true;
  });
  setUp(() {
    SharedPreferences.setMockInitialValues({'store_id': 'store-1'});
    Get.reset();
    repo = _MockRepo();
    ReasonPicker.testOverride = (_) async => const PosReasonChoice('wrong_item', '');
    when(() => repo.lastErrorCode).thenReturn(null);
    when(() => repo.lastErrorReasons).thenReturn(const []);
    when(() => repo.lastCreditNote).thenReturn({'id': 'cn1', 'number': 'CN-1', 'totalMinor': 37500});
  });
  tearDown(() {
    Get.reset();
    ReasonPicker.testOverride = null;
  });

  Future<PosReturnController> make(PosSaleModel sale) async {
    when(() => repo.getSaleById('sale-1')).thenAnswer((_) async => sale);
    final c = PosReturnController(repository: repo, saleId: 'sale-1', approval: ({required String reason, PosRepository? repository}) async => null);
    Get.put(c);
    await c.load();
    await Future<void>.delayed(Duration.zero);
    return c;
  }

  group('the sale line in grams', () {
    test('a weighed line works in grams: sold 1234, nothing returned', () {
      final it = weighedSale().items.single;
      expect(it.isWeighed, isTrue);
      expect(it.soldUnits, 1234);
      expect(it.refundedUnits, 0);
      expect(it.refundableUnits, 1234);
      expect(it.serverQty(500), 0.5);
    });
    test('a part already returned (fractional refundedQty) shrinks what is left', () {
      final it = weighedSale(refunded: 0.4).items.single;
      expect(it.refundedUnits, 400);
      expect(it.refundableUnits, 834);
    });
    test('a whole-piece line is unchanged', () {
      final it = PosSaleItemModel.fromJson({'_id': 'a', 'productId': 'p', 'name': 'Tea', 'qty': 3, 'price': 2.0, 'lineTotal': 6.0, 'refundedQty': 1});
      expect((it.soldUnits, it.refundedUnits, it.serverQty(2)), (3, 1, 2));
    });
  });

  group('the return controller', () {
    test('credit for 0.5 kg = 92550 × 500 / 1234, rounded half up', () async {
      final c = await make(weighedSale());
      c.setQty('w1', 500);
      expect(c.estimateMinor, (92550 * 500 / 1234).round());
      expect(c.estimateMinor, 37500);
    });
    test('the weight is capped at what is left', () async {
      final c = await make(weighedSale(refunded: 0.4));
      c.setQty('w1', 5000);
      expect(c.qty['w1'], 834);
    });
    test('two part returns add up to the whole line to the minor unit', () async {
      final c = await make(weighedSale());
      c.setQty('w1', 400);
      final first = c.estimateMinor!;
      Get.reset();
      final c2 = await make(weighedSale(refunded: 0.4));
      c2.setQty('w1', 834);
      expect(first + c2.estimateMinor!, 92550);
    });
    test('the request carries kilograms, not grams', () async {
      final c = await make(weighedSale());
      c.setQty('w1', 350);
      when(() => repo.refundSale(any(), items: any(named: 'items'), reasonCode: any(named: 'reasonCode'), reason: any(named: 'reason'), receiptPresented: any(named: 'receiptPresented'), approverToken: any(named: 'approverToken'), refundTo: any(named: 'refundTo')))
          .thenAnswer((_) async => (success: true, refundedAmount: 323.9, newStatus: 'partially_refunded', message: null, tenders: <PosPaymentLine>[]));
      await c.confirm();
      final sent = verify(() => repo.refundSale(any(), items: captureAny(named: 'items'), reasonCode: any(named: 'reasonCode'), reason: any(named: 'reason'), receiptPresented: any(named: 'receiptPresented'), approverToken: any(named: 'approverToken'), refundTo: any(named: 'refundTo'))).captured.single as List;
      expect((sent.single as Map)['qty'], 0.35);
    });
    test('a weight label sets the returned weight; a price label converts at the price per kg', () async {
      final c = await make(weighedSale());
      const rule = ScaleRule(prefix: '22', mode: ScaleMode.weight);
      expect(c.scanLine(ScaleBarcodeParser.build(rule, '00042', 600)), isTrue);
      expect(c.qty['w1'], 600);
      const price = ScaleRule(prefix: '21', mode: ScaleMode.price);
      expect(c.scanLine(ScaleBarcodeParser.build(price, '00042', 15000)), isTrue); // 150.00 at 750/kg = 200 g
      expect(c.qty['w1'], 200);
    });
    test('a label of an item that is not on the sale is refused', () async {
      final c = await make(weighedSale());
      expect(c.scanLine(ScaleBarcodeParser.build(const ScaleRule(prefix: '22', mode: ScaleMode.weight), '99999', 600)), isFalse);
      expect(c.qty, isEmpty);
    });
  });

  group('the on-device ledger', () {
    LedgerSale ledger() => LedgerSale.fromCart(
      key: 'k1', storeId: 'store-1', createdAt: DateTime.utc(2026, 12, 20), exponent: 2, currency: 'PKR', discountMinor: 0, taxMinor: 0, totalMinor: 92550,
      tenders: [const LedgerTender('cash', 92550)],
      items: [(name: 'Apples 1.234 kg', variantId: 'v1', productId: 'p1', qty: 1, unitMinor: 75000, grossMinor: 92550, taxable: true, isCustom: false)],
      gramsByLine: {0: 1234},
    );

    test('a weighed line is stored as grams with the per-kg price', () {
      final l = ledger().lines.single;
      expect((l.weighed, l.qty, l.unitMinor, l.returnable), (true, 1234, 75000, 1234));
      final back = LedgerSale.fromJson(ledger().toJson()).lines.single;
      expect((back.weighed, back.qty), (true, 1234));
    });
    test('credit for part of the weight uses the same half-up proration as the server', () {
      final c = ledger().credit({0: 500});
      expect(c.creditMinor, 37500);
    });
    test('part returns add up to the whole line', () {
      final s = ledger();
      final a = s.credit({0: 400}).creditMinor;
      s.lines[0].returnedQty = 400;
      final b = s.credit({0: 834}).creditMinor;
      expect(a + b, 92550);
    });
    test('more than is left is refused in kilograms', () {
      final s = ledger();
      s.lines[0].returnedQty = 1000;
      expect(() => s.credit({0: 300}), throwsA(isA<LedgerRefusal>().having((e) => e.message, 'message', contains('0.234 kg'))));
    });
    test('the server qty for the queued return is kg', () {
      expect(ledger().lines[0].serverQty(350), 0.35);
    });
    test('a server sale with a fractional qty is read as grams', () {
      final s = LedgerSale.fromServerSale({
        '_id': 's1', 'storeId': 'store-1', 'createdAt': '2026-12-20T10:00:00Z', 'currency': 'PKR', 'totalMinor': 92550,
        'items': [{'name': 'Apples', 'qty': 1.234, 'priceMinor': 75000, 'lineTotalMinor': 92550, 'taxMinor': 0, 'refundedQty': 0.4}],
        'payments': [{'method': 'cash', 'amountMinor': 92550}],
      }, exponent: 2);
      final l = s.lines.single;
      expect((l.weighed, l.qty, l.returnedQty), (true, 1234, 400));
    });
    test('the planner credits a part-weight cash return', () {
      final plan = OfflineReturnPlanner.plan(ledger(), {0: 500}, rules: const OfflineReturnRules(cashierReturnsEnabled: true, isManager: true), now: DateTime.utc(2026, 12, 21));
      expect(plan.creditMinor, 37500);
    });
  });

  group('the explicit unit marker (exactly whole kilograms)', () {
    Map<String, dynamic> line({String? soldBy, num qty = 2, num refunded = 0}) => {
      '_id': 'w2', 'productId': 'p', 'variantId': 'v', 'name': 'Rice', 'sku': '00077', 'qty': qty, 'price': 100.0, 'lineTotal': 200.0, 'refundedQty': refunded,
      'netMinor': 20000, 'taxMinor': 0, 'soldBy': ?soldBy, if (soldBy == 'weight') ...{'weightGrams': (qty * 1000).round(), 'pricePerKgMinor': 10000},
    };

    test('2.000 kg with the marker is a weighed line of 2000 g — not 2 pieces', () {
      final it = PosSaleItemModel.fromJson(line(soldBy: 'weight'));
      expect((it.isWeighed, it.soldUnits, it.refundableUnits, it.qty), (true, 2000, 2000, 1));
      expect(it.serverQty(500), 0.5);
    });
    test('the same numbers WITHOUT the marker keep the old reading: 2 pieces', () {
      final it = PosSaleItemModel.fromJson(line());
      expect((it.isWeighed, it.soldUnits, it.qty), (false, 2, 2));
    });
    test('an explicit "unit" line is never weight', () {
      expect(PosSaleItemModel.fromJson(line(soldBy: 'unit')).isWeighed, isFalse);
    });
    test('part of a whole-kg line already returned: the rest is in grams, the whole line is not "fully refunded"', () {
      final it = PosSaleItemModel.fromJson(line(soldBy: 'weight', refunded: 0.75));
      expect((it.refundedUnits, it.refundableUnits, it.isFullyRefunded), (750, 1250, false));
      expect(PosSaleItemModel.fromJson(line(soldBy: 'weight', refunded: 2)).isFullyRefunded, isTrue);
    });
    test('the return controller credits 0.5 kg of an exact 2 kg line at a quarter of it, and sends 0.5 (kg)', () async {
      final sale = PosSaleModel.fromJson({
        '_id': 'sale-1', 'saleNumber': 'POS-2', 'storeId': 'store-1', 'sessionId': 's', 'registerId': 'r', 'employeeId': 'e', 'status': 'completed', 'currency': 'PKR', 'currencyExponent': 2,
        'subtotal': 200.0, 'discount': 0, 'tax': 0, 'total': 200.0, 'paymentMethod': 'cash', 'createdAt': '2026-11-06T10:00:00.000Z', 'items': [line(soldBy: 'weight')], 'payments': [{'method': 'cash', 'amount': 200.0}],
      });
      final c = await make(sale);
      c.setQty('w2', 500);
      expect(c.estimateMinor, 5000);
      c.setQty('w2', 99999);
      expect(c.qty['w2'], 2000);
      expect(c.scanLine(ScaleBarcodeParser.build(const ScaleRule(prefix: '22', mode: ScaleMode.weight), '00077', 750)), isTrue);
      expect(c.qty['w2'], 750);
    });
    test('ledger: a server sale with the marker is weighed even at exactly 2 kg; without it, pieces', () {
      Map<String, dynamic> sale(Map<String, dynamic> item) => {
        '_id': 's1', 'storeId': 'store-1', 'createdAt': '2026-12-20T10:00:00Z', 'currency': 'PKR', 'totalMinor': 20000, 'items': [item], 'payments': [{'method': 'cash', 'amountMinor': 20000}],
      };
      final w = LedgerSale.fromServerSale(sale({'name': 'Rice', 'qty': 2, 'soldBy': 'weight', 'weightGrams': 2000, 'priceMinor': 10000, 'lineTotalMinor': 20000, 'taxMinor': 0}), exponent: 2).lines.single;
      expect((w.weighed, w.qty), (true, 2000));
      final u = LedgerSale.fromServerSale(sale({'name': 'Rice', 'qty': 2, 'priceMinor': 10000, 'lineTotalMinor': 20000, 'taxMinor': 0}), exponent: 2).lines.single;
      expect((u.weighed, u.qty), (false, 2));
    });
  });
}
