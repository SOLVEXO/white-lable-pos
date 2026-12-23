// L5 (UI wiring) — a gift card on the cart: applied as a split tender, redeemed only at Charge, masked on the wire, reversed when the sale
// does not happen; offline it fast-fails with a clear message.
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/promotions/gift_card_tender.dart';
import 'package:solvexo_pos/app/data/promotions/promotion_cache.dart';
import 'package:solvexo_pos/app/data/services/server_capabilities.dart';
import 'package:solvexo_pos/app/modules/pos_home/controllers/pos_home_controller.dart';

import 'support/sale_harness.dart';

void main() {
  SaleHarness.setUpAllShared();
  late SaleHarness h;
  late PosHomeController c;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ServerCapabilities.releaseTwo.value = true;
    ServerCapabilities.features..clear()..add('giftCards');
    PromotionCache.shared = PromotionCache(repository: MockPosRepository(), storeId: () async => 'store-1');
    h = SaleHarness();
    h.putController();
    c = h.c;
    c.storeId.value = 'store-1';
    c.cartItems.add(CartItem(product: product('a', price: 50), variant: product('a', price: 50).variants.first, qty: 2)); // 100.00
  });
  tearDown(() {
    ServerCapabilities.features.clear();
    Get.reset();
  });

  void stubBalance(Map<String, dynamic>? card) => when(() => h.repo.giftCardBalance('store-1', any())).thenAnswer((_) async => card);

  test('a card with less than the total becomes a gift row plus a cash row for the rest', () async {
    stubBalance({'code': 'GC-1234', 'balance': 30.0, 'status': 'active'});
    expect(await c.addGiftCard('gc-1234'), isNull);
    expect(c.isSplitPayment.value, isTrue);
    expect(c.giftCardLines.single.amountValue, 30);
    expect(c.splitLines.last.method.value, 'cash');
    expect(c.splitLines.last.amountValue, 70);
  });

  test('a card worth more than the total only takes what is due', () async {
    stubBalance({'code': 'GC-9', 'balance': 500.0, 'status': 'active'});
    expect(await c.addGiftCard('GC-9'), isNull);
    expect(c.giftCardLines.single.amountValue, 100);
    expect(c.splitLines, hasLength(1));
  });

  test('the same card twice, an empty card and an inactive card are refused with words', () async {
    stubBalance({'code': 'GC-1', 'balance': 10.0, 'status': 'active'});
    expect(await c.addGiftCard('GC-1'), isNull);
    expect(await c.addGiftCard('GC-1'), contains('already'));
    stubBalance({'code': 'GC-2', 'balance': 0.0, 'status': 'active'});
    expect(await c.addGiftCard('GC-2'), contains('no balance'));
    stubBalance({'code': 'GC-3', 'balance': 10.0, 'status': 'disabled'});
    expect(await c.addGiftCard('GC-3'), contains('disabled'));
    stubBalance(null);
    expect(await c.addGiftCard('GC-4'), contains('not found'));
  });

  test('the wire reference is masked (last 4 only); the full code stays on the till', () async {
    stubBalance({'code': 'ABCD-WXYZ-1234', 'balance': 100.0, 'status': 'active'});
    await c.addGiftCard('ABCD-WXYZ-1234');
    final line = c.paymentLinesForTest()!.single;
    expect(line['method'], 'other');
    expect(line['reference'], 'GC:••1234');
    expect(c.giftCardLines.single.reference.text, 'GC:ABCD-WXYZ-1234');
  });

  test('without the server capability the till says so', () async {
    ServerCapabilities.features.clear();
    expect(await c.addGiftCard('GC-1'), contains('not available'));
  });

  test('queued reversals survive and are retried', () async {
    await GiftCardReversals.add('store-1', 'k1:GC-1');
    await GiftCardReversals.add('store-1', 'k1:GC-1'); // no duplicate
    expect(await GiftCardReversals.pending(), hasLength(1));
    var calls = 0;
    when(() => h.repo.giftCardReverse('store-1', saleRef: 'k1:GC-1')).thenAnswer((_) async {
      calls++;
      return (success: calls > 1, connectivityError: calls == 1, retryable: true, code: null, message: null, data: null);
    });
    await GiftCardReversals.drain(h.repo);
    expect(await GiftCardReversals.pending(), hasLength(1)); // still failing → kept
    await GiftCardReversals.drain(h.repo);
    expect(await GiftCardReversals.pending(), isEmpty);
  });
}
