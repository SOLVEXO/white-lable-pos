// L5 (UI wiring) — the cart applies the cached promotions: totals, stacking with a coupon, precedence of a manual discount, the
// payload the till sends and the cache's delta sync (tombstones, policy).
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/promotions/promotion_cache.dart';
import 'package:solvexo_pos/app/data/promotions/promotion_engine.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/modules/pos_home/controllers/pos_home_controller.dart';

import 'support/sale_harness.dart';

void main() {
  SaleHarness.setUpAllShared();
  late SaleHarness h;
  late PosHomeController c;

  const tenOff = Promotion(id: 'p1', name: 'Ten off', kind: 'percentage', value: 10);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PromotionCache.shared = PromotionCache(repository: MockPosRepository(), storeId: () async => 'store-1');
    h = SaleHarness();
    h.putController();
    c = h.c;
    c.cartItems.add(CartItem(product: product('a', price: 50), variant: product('a', price: 50).variants.first, qty: 2)); // 100.00
  });
  tearDown(Get.reset);

  test('no promotions cached → totals unchanged', () {
    expect(c.promoLines, isEmpty);
    expect(c.total, 100);
  });

  test('a cached promotion takes its amount off the total and is listed as a promotion line', () {
    PromotionCache.shared.promotions.assignAll([tenOff]);
    expect(c.promoLines.single.name, 'Ten off');
    expect(c.promoLines.single.amountMinor, 1000);
    expect(c.discountValue, 10);
    expect(c.total, 90);
  });

  test('a typed manual discount wins: promotions step aside', () {
    PromotionCache.shared.promotions.assignAll([tenOff]);
    c.discountController.text = '5';
    c.isPercentDiscount.value = false;
    expect(c.promoLines, isEmpty);
    expect(c.total, 95);
  });

  test('a coupon stacks on what the promotion left (promotion first)', () {
    PromotionCache.shared.promotions.assignAll([tenOff]);
    c.appliedCoupon.value = const PosAppliedCoupon(code: 'TAKE10', discountType: 'percentage', discountValue: 10);
    expect(c.discountValue, 19); // 10 + 10% of 90
    expect(c.total, 81);
  });

  test('an exclusive promotion that wins blocks the coupon', () {
    PromotionCache.shared.promotions.assignAll([const Promotion(id: 'x', name: 'Mega', kind: 'percentage', value: 30, exclusive: true), tenOff]);
    c.appliedCoupon.value = const PosAppliedCoupon(code: 'TAKE10', discountType: 'percentage', discountValue: 10);
    expect(c.promo.blocksCoupon, isTrue);
    expect(c.total, 70);
  });

  test('a discount above the store maximum asks for a manager', () {
    PromotionCache.shared.promotions.assignAll([tenOff]);
    PromotionCache.shared.maxDiscountPercent.value = 5;
    expect(c.promoNeedsManager, isTrue);
    PromotionCache.shared.maxDiscountPercent.value = 20;
    expect(c.promoNeedsManager, isFalse);
  });

  group('PromotionCache delta sync', () {
    test('merges changes, removes tombstoned ones, keeps the policy, survives a restart (offline)', () async {
      final repo = MockPosRepository();
      var call = 0;
      when(() => repo.promotionsDelta(any(), since: any(named: 'since'))).thenAnswer((_) async {
        call++;
        if (call == 2 || call == 4) return (items: <Map<String, dynamic>>[], removedIds: <String>[], cursor: 'same', maxDiscountPercent: 15.0); // the page that says "no more"
        return call == 1
            ? (items: [<String, dynamic>{'id': 'p1', 'name': 'Ten off', 'kind': 'percentage', 'value': 10}, <String, dynamic>{'id': 'p2', 'name': 'Two', 'kind': 'percentage', 'value': 2}], removedIds: <String>[], cursor: 'c1', maxDiscountPercent: 15.0)
            : (items: <Map<String, dynamic>>[], removedIds: ['p2'], cursor: 'c2', maxDiscountPercent: 15.0);
      });
      final cache = PromotionCache(repository: repo, storeId: () async => 'store-1');
      await cache.refresh();
      expect(cache.promotions.map((p) => p.id), ['p1', 'p2']);
      expect(cache.maxDiscountPercent.value, 15);
      await cache.refresh();
      expect(cache.promotions.map((p) => p.id), ['p1']);
      // a fresh cache object (app restart) reads the saved copy without any network
      final again = PromotionCache(repository: MockPosRepository(), storeId: () async => 'store-1');
      await again.loadLocal();
      expect(again.promotions.map((p) => p.id), ['p1']);
      expect(again.maxDiscountPercent.value, 15);
    });

    test('unreachable server keeps the saved copy', () async {
      final repo = MockPosRepository();
      when(() => repo.promotionsDelta(any(), since: any(named: 'since'))).thenAnswer((_) async => null);
      final cache = PromotionCache(repository: repo, storeId: () async => 'store-1');
      cache.promotions.assignAll([tenOff]);
      await cache.refresh();
      expect(cache.promotions, hasLength(1));
    });
  });
}
